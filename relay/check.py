"""Match the nested call / return trace, independently check both ledgers."""
import argparse
from pathlib import Path
import re
from statistics import median
import subprocess

OUT = Path(__file__).resolve().parents[1] / "build/relay"
CASES = ("fast", "delay", "exhaust", "cancel")
N = 0x3000000
RESULT = ~(0xcade + 17 + N * (N + 1) // 2) & ((1 << 64) - 1)


def trace(case, addr, parked):
    log = (OUT / f"{case}.log").read_text()
    ips = [int(pc, 16) for pc in re.findall(
        r"Exception return from AArch64 EL1 to AArch64 EL0 PC (0x\w+)", log)]
    irq = [int(pc, 16) for pc in re.findall(r"\[IRQ\][^\[]*?with ELR (0x\w+)", log)]
    expected = [addr[n] for n in ("client", "mux", "compiler", "patron",
                                  "patron_refused", "stale_refused",
                                  "agent", "agent_refused")]
    if case != "cancel":
        expected += [addr["patron_ready"], parked, addr["mux_received"], addr["mux_refused"]]
    expected.append(addr["client_received"])
    if irq != [parked] or ips != expected or "handled as PSCI call" not in log:
        raise RuntimeError(f"{case}: unexpected return path or timer PC")


def run(engine, case):
    args = ["qemu-system-aarch64", "-machine", "virt,gic-version=3", "-smp", "1",
            "-cpu", "host" if engine == "hvf" else "cortex-a53", "-accel", engine,
            "-m", "1G", "-nodefaults", "-display", "none", "-nic", "none",
            "-no-reboot", "-serial", "stdio", "-kernel", str(OUT / f"{case}.img")]
    if engine == "tcg":
        args += ["-d", "int", "-D", str(OUT / f"{case}.log")]
    result = subprocess.run(args, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                            check=True, timeout=5, text=True)
    (hz, grant, spent_a, root_a, spent_b, root_b, mux_block, mux_wake, mux_left,
     parked_time, park_charge, agent, pc, resume, blocked, value) = (
         int(v, 16) for v in result.stdout.splitlines())
    addr = {key: int(ip, 16) for ip, key in re.findall(
        r"^([0-9a-f]+) <(\w+)>:", (OUT / f"{case}.dis").read_text(), re.M)}
    unit = hz // 200
    canceled = case == "cancel"
    if not (unit > 0 and grant == unit * (1 if case == "exhaust" else 8)
            and unit <= spent_a <= grant and (spent_a == grant) == (case == "exhaust")
            and root_a + spent_a == 10 * unit and root_b + spent_b == 200 * unit
            and (spent_b == 0) == canceled and root_b > 0
            and 0 < mux_left <= mux_wake == mux_block < 2 * unit
            and (mux_left == mux_wake) == canceled
            and park_charge == 0 and 0 < agent <= parked_time < blocked
            and (case != "delay" or agent >= hz // 40)
            and pc - addr["work"] in (0, 4, 8)
            and resume == (0 if canceled else pc)
            and value == (1 if canceled else RESULT)):
        raise RuntimeError(f"{case}: failed reply or accounting checks\n{result.stdout}")
    if engine == "tcg":
        trace(case, addr, pc)
    ticks = (blocked, spent_a, spent_b, 2 * unit - mux_left, parked_time, agent)
    return tuple(t * 1000 / hz for t in ticks) + (park_charge, mux_block - mux_wake)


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
        blocked, a, b, mux, gap, agent, wait_a, wait_mux = map(median, zip(*rows))
        print(f"{name:7} PASS  client blocked {blocked:9.6f}  compiler A {a:.6f} "
              f"B {b:.6f}  mux {mux:.6f}  parked {gap:.6f}  agent {agent:.6f}  "
              f"wait charges A/mux {wait_a:g}/{wait_mux:g} ticks")
