"""Exercise independent EL0 continuations and verify CPU 0's final account."""
import argparse
from pathlib import Path
import re
import subprocess

OUT = Path(__file__).resolve().parents[1] / "build/duplex"


def trace(n):
    log = (OUT / "trace.log").read_text()
    dis = (OUT / "trace.dis").read_text()
    symbols = {label: int(pc, 16) for pc, label in re.findall(
        r"^([0-9a-f]+) <(\w+)>:", dis, re.M)}
    pcs = [int(pc, 16) for pc in re.findall(
        r"Exception return from AArch64 EL1 to AArch64 EL0 PC (0x\w+)", log)]
    if (len(pcs) != 4 + 3 * n or pcs[:4] != [symbols[label] for label in
            ("client_a", "bad_slot", "activated", "duplicate_denied")]
            or log.count("[SVC] on CPU 1") != n or log.count("[SVC] on CPU 0") != 4 + 2 * n
            or log.count("handled as PSCI call") != 2 or "[IRQ]" in log):
        raise RuntimeError("unexpected startup or EL0 exception counts")
    for i in range(n):
        a, b, wake = pcs[4 + 3*i:7 + 3*i]
        # Two vCPUs can enter their respective EL0 continuations in either order.
        if ({a, b} != {symbols["callback" if i == 0 else "cancel_again"],
                       symbols["service" if i == 0 else "receive_next"]}
                or wake != symbols["received"]):
            raise RuntimeError(f"wrong actor or duplicate wake at call {i+1}")


def boot(engine, name):
    n = 8 if name == "trace" else 4096
    args = ["qemu-system-aarch64", "-machine", "virt,gic-version=3", "-smp", "2",
            "-cpu", "host" if engine == "hvf" else "cortex-a53", "-accel", engine,
            "-m", "1G", "-nodefaults", "-display", "none", "-nic", "none",
            "-no-reboot", "-serial", "stdio", "-kernel", str(OUT / f"{name}.img")]
    if engine == "tcg" and name == "trace":
        args += ["-d", "int", "-D", str(OUT / "trace.log")]
    result = subprocess.run(args, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                            check=True, timeout=10, text=True)
    (hz, initial, calls, spent, available, wakes, grant, force_cancel, force_reply,
     cancel, reply, duplicate, stale, retries, wins, command) = (
        int(v, 16) for v in result.stdout.splitlines())
    if not (initial == hz * 10 == spent + available and grant == hz // 20
            and 0 < spent <= n * grant and force_cancel == force_reply == n // 4
            and cancel + reply == n // 2 and command == 0
            and n == calls == wins == wakes == duplicate == stale):
        raise RuntimeError(f"incorrect state at shutdown\n{result.stdout}")
    if name == "trace" and engine == "tcg":
        trace(n)
    return cancel, reply, retries


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("engine", choices=("tcg", "hvf"))
    parser.add_argument("--runs", type=int, default=1)
    args = parser.parse_args()
    if args.runs <= 0:
        parser.error("runs must be positive")
    boot(args.engine, "trace")
    print("Activation, rejected reuse and 8-call smoke test passed")
    samples = [boot(args.engine, "stress") for _ in range(args.runs)]
    cancel, reply, retries = map(sum, zip(*samples))
    n = args.runs * 4096
    print(f"{args.engine} {args.runs} stress boots, {n} calls passed")
    print(f"Forced cancel {n//4}, reply before report {n//8}, report before cancel {n//8}")
    print(f"Unforced races won by cancel {cancel}, reply {reply}, exclusive retries {retries}")
    print(f"One winner and one wake per call, {n} duplicate and {n} stale reports rejected")
