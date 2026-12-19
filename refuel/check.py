"""Verify both independent account ledgers and the actual TCG return path."""
import argparse
from pathlib import Path
import re
from statistics import median
import subprocess

OUT = Path(__file__).resolve().parents[1] / "build/refuel"
CASES = ("finish", "spin", "exhaust")


def trace(case, addr, parked):
    log = (OUT / f"{case}.log").read_text()
    pcs = [int(pc, 16) for pc in re.findall(
        r"Exception return from AArch64 EL1 to AArch64 EL0 PC (0x\w+)", log)]
    irq = [int(pc, 16) for pc in re.findall(r"\[IRQ\][^\[]*?with ELR (0x\w+)", log)]
    # Inspect actual ERETs, including the two test actors between sponsors.
    targets = [addr[k] for k in ("child", "outsider", "patron", "rival",
                                 "parent_replay", "patron_run", "replay")]
    if (len(irq) != (1 if case == "finish" else 2) or irq[0] != parked
            or any(pc - addr["work"] not in (0, 4, 8, 12) for pc in irq)
            or [pc for pc in pcs if pc in targets] != targets
            or [pc for pc in pcs if pc >= addr["child"]] != [addr["child"], parked]
            or pcs[pcs.index(addr["child"]) + 1] != addr["first_stop"] - 4
            or pcs[pcs.index(addr["patron_run"]) + 1] != parked
            or pcs[pcs.index(parked) + 1] != addr["second_stop"] - 4
            or "handled as PSCI call" not in log):
        raise RuntimeError(f"{case}: inconsistent handoffs in TCG trace")


def run(engine, case):
    args = ["qemu-system-aarch64", "-machine", "virt,gic-version=3", "-smp", "1",
            "-cpu", "host" if engine == "hvf" else "cortex-a53", "-accel", engine,
            "-m", "1G", "-nodefaults", "-display", "none", "-nic", "none",
            "-no-reboot", "-serial", "stdio", "-kernel", str(OUT / f"{case}.img")]
    if engine == "tcg":
        args += ["-d", "int", "-D", str(OUT / f"{case}.log")]
    result = subprocess.run(args, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                            check=True, timeout=5, text=True)
    (hz, grant_a, spent_a, balance_a, refund_a, grant_b, spent_b, balance_b, refund_b,
     parked, resumed, first, last, sp, done, refused) = (
         int(v, 16) for v in result.stdout.splitlines())
    dis = (OUT / f"{case}.dis").read_text()
    addr = {key: int(pc, 16) for pc, key in
            re.findall(r"^([0-9a-f]+) <(\w+)>:", dis, re.M)}
    unit = hz // 200
    if not (parked == resumed and parked - addr["work"] in (0, 4, 8, 12)
            and sp == addr["_start"] + 14 * 4096 - 16 and 0 < first < last
            and done == int(case == "finish") and refused == 11 + done
            and grant_a == grant_b == (unit if case == "exhaust" else 8 * unit)
            and spent_a >= unit > 0 and spent_b > 0
            and spent_a + refund_a == grant_a and spent_b + refund_b == grant_b
            and balance_a + spent_a == 3 * (hz // 50)
            and balance_b + spent_b == 4 * (hz // 50)
            and ((refund_a == refund_b == 0) if case == "exhaust"
                 else (refund_a > 0 and refund_b > 0))):
        raise RuntimeError(f"{case}: register or accounting check failed\n{result.stdout}")
    if engine == "tcg":
        trace(case, addr, parked)
    return (parked, first, last, *(t * 1000 / hz for t in
                                    (spent_a, refund_a, spent_b, refund_b)))


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("engine", choices=("tcg", "hvf"))
    parser.add_argument("--runs", type=int, default=1)
    args = parser.parse_args()
    if args.runs < 1:
        parser.error("--runs must be positive")
    print(f"{args.engine} medians of {args.runs} runs in ms, last PC and counters")
    for name in CASES:
        rows = [run(args.engine, name) for _ in range(args.runs)]
        pc, before, after = rows[-1][:3]
        a, ra, b, rb = map(median, zip(*(row[3:] for row in rows)))
        print(f"{name:7} PASS  PC {pc:#x}  X24 {before} -> {after}  "
              f"A spent {a:.6f} refund {ra:.6f}  B spent {b:.6f} refund {rb:.6f}")
