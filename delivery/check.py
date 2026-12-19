"""Verify the return path, including each timer interruption and resumption."""
import argparse
from pathlib import Path
import re
from statistics import median
import subprocess

OUT = Path(__file__).resolve().parents[1] / "build/delivery"
CASES = ("rescue", "delay", "short", "cancel")
N, M = 0x3000000, 0x8000000
COMPILED = 0xcade + 17 + N * (N + 1) // 2
RESULT = ~(COMPILED + M * (M + 1) // 2) & ((1 << 64) - 1)


def trace(case, addr, last_pc, stops):
    log = (OUT / f"{case}.log").read_text()
    ips = [int(pc, 16) for pc in re.findall(
        r"Exception return from AArch64 EL1 to AArch64 EL0 PC (0x\w+)", log)]
    irq = [int(pc, 16) for pc in re.findall(r"\[IRQ\][^\[]*?with ELR (0x\w+)", log)]
    if (len(irq) != stops + 1 or irq[-1] != last_pc
            or any(pc - addr["work"] not in (0, 4, 8) for pc in irq)):
        raise RuntimeError(f"{case}: unexpected IRQs {irq}")
    path = ["client", "mux", "compiler", "patron", "patron_refused", "agent",
            "patron_ready", irq[0], "mux_received", "mux_parked", "forge_refused",
            "cancel_refused", "slot_refused", "amount_refused"]
    if case == "short":
        path += [irq[1], "parked_again", "stale_refused"]
    if case != "cancel":
        path += [irq[-1], "inner_refused"]
    path.append("client_received")
    if ips != [addr.get(n, n) for n in path] or "handled as PSCI call" not in log:
        raise RuntimeError(f"{case}: unexpected ERET sequence {ips}")


def run(engine, case):
    args = ["qemu-system-aarch64", "-machine", "virt,gic-version=3", "-smp", "1",
            "-cpu", "host" if engine == "hvf" else "cortex-a53", "-accel", engine,
            "-m", "1G", "-nodefaults", "-display", "none", "-nic", "none",
            "-no-reboot", "-serial", "stdio", "-kernel", str(OUT / f"{case}.img")]
    if engine == "tcg":
        args += ["-d", "int", "-D", str(OUT / f"{case}.log")]
    result = subprocess.run(args, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                            check=True, timeout=5, text=True)
    (hz, replies, raw, value, reserve, left, spent, refund, control, waited, stops,
     resumes, pc, resume_pc, blocked, compiler_b) = (
         int(v, 16) for v in result.stdout.splitlines())
    addr = {key: int(ip, 16) for ip, key in re.findall(
        r"^([0-9a-f]+) <(\w+)>:", (OUT / f"{case}.dis").read_text(), re.M)}
    canceled = case == "cancel"
    if not (replies == 1 and raw == COMPILED and value == (1 if canceled else RESULT)
            and 0 < reserve <= 2 * (hz // 200) and left == 0
            and spent + refund == hz and refund > 0 and (spent == 0) == canceled
            and (case != "short" or spent > hz // 200)
            and 0 < control == waited < blocked and 0 < compiler_b < blocked
            and (case not in ("delay", "cancel") or waited >= hz // 40)
            and stops == (2 if case == "short" else 1)
            and resumes == (0 if canceled else stops)
            and pc - addr["work"] in (0, 4, 8)
            and resume_pc == (0 if canceled else pc)):
        raise RuntimeError(f"{case}: failed return or accounting checks\n{result.stdout}")
    if engine == "tcg":
        trace(case, addr, pc, stops)
    return tuple(t * 1000 / hz for t in (blocked, compiler_b, reserve, waited, spent))


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("engine", choices=("tcg", "hvf"))
    parser.add_argument("--runs", type=int, default=1)
    args = parser.parse_args()
    if args.runs < 1:
        parser.error("--runs must be positive")
    samples = {name: [] for name in CASES}
    for i in range(args.runs):
        for name in (CASES if i % 2 == 0 else reversed(CASES)):
            samples[name].append(run(args.engine, name))
    print(f"{args.engine} medians of {args.runs} runs in ms, result {RESULT:#x}")
    for name, rows in samples.items():
        blocked, b, mux, gap, c = map(median, zip(*rows))
        print(f"{name:7} PASS  client blocked {blocked:9.6f}  compiler B {b:.6f} "
              f"mux reserve at return {mux:.6f}  parked {gap:.6f}  mux C {c:.6f}")
