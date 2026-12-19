"""Check guest counter conservation, epoch reuse and every preempted PC."""
import argparse
from pathlib import Path
import re
import subprocess
from statistics import median

OUT = Path(__file__).resolve().parents[1] / "build/budget"
CASES = ("direct", "nested", "resume", "exhausted", "leaf", "armed")
FORWARDED = {"nested": 5, "leaf": 1, "armed": 5}


def trace(name):
    log = (OUT / f"{name}.log").read_text()
    dis = (OUT / f"{name}.dis").read_text()
    addr = {key: int(pc, 16) for pc, key in
            re.findall(r"^([0-9a-f]+) <(\w+)>:", dis, re.M)}
    pcs = [int(pc, 16) for pc in re.findall(
        r"Exception return from AArch64 EL1 to AArch64 EL0 PC (0x\w+)", log)]
    irq = [(int(pc, 16), int(dest, 16)) for pc, dest in re.findall(
        r"\[IRQ\][^\[]*?with ELR (0x\w+)[^\[]*?return from AArch64 EL1 to AArch64 EL0 PC (0x\w+)", log)]
    loop = addr["grandchild" if name in FORWARDED else "child_busy"]
    returns = ["revoked" if name == "armed" else "paused"]
    if name == "resume":
        returns.append("resumed")
    # The allow macro checks X0 in the instruction before the named label.
    if (len(irq) != len(returns) or log.count("[IRQ]") != len(returns)
            or "handled as PSCI call" not in log
            or any(pc - loop not in (0, 4) or dest != addr[label] - 4
                   for (pc, dest), label in zip(irq, returns))
            or any(pcs.count(addr[k]) != 1 for k in ("child", "sibling", "replacement"))):
        raise RuntimeError(f"{name} unexpected interrupt or handoff")
    if name == "resume" and pcs[pcs.index(irq[0][1]) + 1] != irq[0][0]:
        raise RuntimeError("control did not resume the exact interrupted PC")
    ack = pcs.index(addr["revoked"] - 4)
    if any(addr["child"] <= pc < addr["sibling"] for pc in pcs[ack:]):
        raise RuntimeError("revoked branch resumed after acknowledgement")


def run(engine, name):
    args = ["qemu-system-aarch64", "-machine", "virt,gic-version=3", "-smp", "1",
            "-cpu", "host" if engine == "hvf" else "cortex-a53", "-accel", engine,
            "-m", "1G", "-nodefaults", "-display", "none", "-nic", "none",
            "-no-reboot", "-serial", "stdio", "-kernel", str(OUT / f"{name}.img")]
    if engine == "tcg":
        args += ["-d", "int", "-D", str(OUT / f"{name}.log")]
    result = subprocess.run(args, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                            check=True, timeout=5, text=True)
    if engine == "tcg":
        trace(name)
    (hz, issued, forwarded, spent, direct, nested, refund, peer0, peer1,
     interrupts, raw, returned, final_spent, peer_left, fresh, root) = (
         int(v, 16) for v in result.stdout.splitlines())
    unit = hz // 200
    if not (issued == unit * (1 if name == "exhausted" else 8)
            and forwarded == unit * FORWARDED.get(name, 0)
            and interrupts == (2 if name == "resume" else 1)
            and raw >= interrupts * unit and 0 < spent <= raw
            and (raw == spent or name in ("exhausted", "leaf"))
            and (refund == 0) == (name == "exhausted")
            and (nested > 0) == (name in ("nested", "armed"))
            and nested <= forwarded and direct <= issued - forwarded
            and issued == spent + refund and refund == direct + nested
            and peer0 == peer1 == hz // 50 and 0 < peer_left < peer1
            and returned == 4 * peer0 - spent and root == returned - 2 * unit
            and 0 < fresh < 2 * unit and final_spent > spent
            and root + final_spent + peer_left + fresh == 5 * peer0):
        raise RuntimeError(f"{name} failed accounting\n{result.stdout}")
    return tuple(t * 1000 / hz for t in (raw, spent, direct, nested, refund, peer1))


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("engine", choices=("tcg", "hvf"))
    parser.add_argument("--runs", type=int, default=1)
    args = parser.parse_args()
    if args.runs < 1:
        parser.error("--runs must be positive")
    print(f"{args.engine} medians of {args.runs} runs in ms")
    for case in CASES:
        rows = [run(args.engine, case) for _ in range(args.runs)]
        raw, spent, direct, nested, refund, peer = map(median, zip(*rows))
        print(f"{case:9} PASS  raw {raw:9.6f} charged {spent:9.6f}  "
              f"child {direct:9.6f} leaf {nested:9.6f} refund {refund:9.6f}  "
              f"sibling {peer:.3f}")
