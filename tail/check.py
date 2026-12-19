"""Check the two race orders, the interrupted mux and direct delivery to A."""
import argparse
from pathlib import Path
import re
from statistics import median
import subprocess

OUT = Path(__file__).resolve().parents[1] / "build/tail"
CASES = ("reply", "cancel", "late")
N = 0x2000000
RESULT_B = 0xb0 + N * (N + 1) // 2
RESULT_A = ~(0xcade + 17) & ((1 << 64) - 1)


def trace(case, addr, pc):
    log = (OUT / f"{case}.log").read_text()
    ips = [int(ip, 16) for ip in re.findall(
        r"Exception return from AArch64 EL1 to AArch64 EL0 PC (0x\w+)", log)]
    irq = [int(ip, 16) for ip in re.findall(r"\[IRQ\][^\[]*?with ELR (0x\w+)", log)]
    path = ["client", "mux", "bad_target", "compiler", "client_b", "mux_b",
            "old_mux_refused"]
    reply = ["compiler_ready", "wrong_client_refused"]
    cancel = ["callback", "wrong_cancel_refused", "wrong_slot_refused"]
    path += (reply if case == "reply" else cancel) + ["a_received"]
    if case == "reply":
        path += cancel + ["cancel_lost"]
    elif case == "late":
        path += reply + ["reply_lost"]
    expected = [addr[n] for n in path] + [pc, addr["b_received"]]
    if irq != [pc] or ips != expected or "handled as PSCI call" not in log:
        raise RuntimeError(f"{case}: unexpected IRQ or ERET sequence {ips}")


def run(engine, case):
    args = ["qemu-system-aarch64", "-machine", "virt,gic-version=3", "-smp", "1",
            "-cpu", "host" if engine == "hvf" else "cortex-a53", "-accel", engine,
            "-m", "1G", "-nodefaults", "-display", "none", "-nic", "none",
            "-no-reboot", "-serial", "stdio", "-kernel", str(OUT / f"{case}.img")]
    if engine == "tcg":
        args += ["-d", "int", "-D", str(OUT / f"{case}.log")]
    result = subprocess.run(args, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                            check=True, timeout=5, text=True)
    (decision, a, ticket_a, pause, charge, pc, resumed, b, ticket_b, hz, scenario,
     paid_a, paid_b, control, count, partial) = (
         int(v, 16) for v in result.stdout.splitlines())
    addr = {key: int(ip, 16) for ip, key in re.findall(
        r"^([0-9a-f]+) <(\w+)>:", (OUT / f"{case}.dis").read_text(), re.M)}
    delta = pc - addr["work"]
    # Between ADD and SUBS, the current term has already been added.
    left = count - (delta == 4)
    if not (CASES[scenario] == case and 0 < decision <= pause and charge == 0
            and (a, ticket_a) == ((RESULT_A, 2) if case == "reply" else (1, 0))
            and b == RESULT_B and ticket_b == 3
            and resumed == pc and delta in (0, 4, 8) and 0 < count < N
            and partial + left * (left + 1) // 2 == RESULT_B
            and paid_a > 0 and paid_b >= hz // 500 and 0 < control <= pause):
        raise RuntimeError(f"{case}: bad result, frame or accounting\n{result.stdout}")
    if engine == "tcg":
        trace(case, addr, pc)
    return decision * 1e6 / hz, pause * 1e6 / hz, paid_b * 1e3 / hz, charge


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
    print(f"{args.engine} medians of {args.runs} boots, B result {RESULT_B:#x}")
    for name, rows in samples.items():
        decision, pause, paid_b, charge = map(median, zip(*rows))
        print(f"{name:7} PASS  IRQ to decision {decision:.3f} us  "
              f"mux paused {pause:.3f} us  B service {paid_b:.6f} ms  "
              f"B charged while paused {charge:g} ticks")
