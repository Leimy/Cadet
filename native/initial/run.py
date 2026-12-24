"""Direct boot with a separate actor ELF and a board grant."""
import argparse
from pathlib import Path
import re
import subprocess

BUILD = Path(__file__).resolve().parents[2] / "build/native/initial"
CONSTRUCT, CONSOLE = 1, 2


def boot(mode, actor, spare, ms, rights, trace=False, cpus=4, endowment=0, period=0):
    args = ["qemu-system-aarch64", "-machine", "virt,gic-version=3",
            "-cpu", "host" if mode == "hvf" else "cortex-a53", "-accel", mode,
            "-smp", str(cpus), "-m", "1G", "-nodefaults", "-display", "none",
            "-nic", "none", "-serial", "stdio", "-no-reboot",
            "-kernel", "kernel.img", "-device", f"loader,file={actor}.elf"]
    images = ("worker", "policy") if actor == "director" else ()
    for image in images:
        args += ["-device", f"loader,file={image}.elf"]
    for i, value in enumerate((rights, spare, ms, len(images), endowment, period)):
        addr = 0x400A0000 + 8 * i
        args += ["-device", f"loader,addr={addr:#x},data={value},data-len=8"]
    if trace:
        args += ["-d", "int", "-D", f"{actor}.trace"]
    output = subprocess.check_output(args, cwd=BUILD, timeout=10, text=True)
    return output


def schedule(mode, spare, ms, cpus):
    output = boot(mode, "director", spare, ms, CONSTRUCT | CONSOLE, mode == "tcg", cpus)
    print(output, end="")
    lines = output.splitlines()
    assert len(lines) == 8 and output.count("PASS ") == 6
    assert "owner collected 42 after two turns" in lines[3]
    bill = re.fullmatch(r"scheduler ticks=(\d+) worker ticks=(\d+) owner balance=(\d+)", lines[4])
    assert bill and all(int(v) > 0 for v in bill.groups())
    if mode == "tcg":
        trace = (BUILD / "director.trace").read_text()
        # Confirm both failures were the intended EL0 memory accesses.
        assert trace.count("[Data Abort]") == 2
        assert re.findall(r"FAR (0x[0-9a-f]+)", trace) == ["0x4022c000", "0x40237ff8"]
        assert trace.count("[IRQ]") >= 2
        print("PASS EL0 fault addresses and both hardware timer interrupts")


def check(mode, cpus):
    for spare, ms in [(2, 100), (7, 250)]:
        output = boot(mode, "chain", spare, ms, CONSTRUCT | CONSOLE, mode == "tcg", cpus)
        print(output, end="")
        lines = output.splitlines()
        n = spare + 1
        assert len(lines) == 2 * n and lines[-1] == f"instances={n}"
        budgets = []
        for i in range(n):
            match = re.fullmatch(f"enter depth={i} rights=3 free={spare-i} ticks=([0-9]+)", lines[i])
            assert match, lines[i]
            grant = int(match[1])
            if budgets:
                assert grant == budgets[-1] - budgets[-1] // 8
            budgets.append(grant)
        remaining = budgets[-1]
        for i in reversed(range(spare)):
            line = lines[-2-i]
            m = re.fullmatch(f"resume depth={i} child-returned=([0-9]+) balance=([0-9]+)", line)
            assert m, line
            refund, balance = map(int, m.groups())
            assert 0 < refund <= remaining
            assert refund <= balance <= budgets[i] - budgets[i+1] + refund
            remaining = balance
        if mode == "tcg":
            trace = (BUILD / "chain.trace").read_text()
            assert trace.count("to AArch64 EL0 PC 0x400a1000") == n
            assert trace.count("0x56000001") == spare
            assert trace.count("0x56000002") == n
    print("PASS nested launches and refunds on the same kernel")

    # Even the first actor needs the right. An invalid boot grant fails closed.
    denied = boot(mode, "chain", 2, 100, CONSOLE, cpus=cpus)
    assert denied.splitlines()[-1] == "constructor denied" and denied.count("enter ") == 1
    for free, time, mask in [(48, 100, 3), (2, 0, 3), (2, 100, 4)]:
        assert not boot(mode, "chain", free, time, mask, cpus=cpus)
    for mask, issuer, period in [(3, 2, 0), (3, 3, 0), (CONSOLE, 3, 100),
                                 (CONSOLE, 1, 0), (3, 0, 200), (3, 1, 99)]:
        assert not boot(mode, "chain", 2, 100, mask, cpus=cpus, endowment=issuer, period=period)
    # The director has extra boot ELFs where the device would need DMA pages.
    assert not boot(mode, "director", 2, 100, CONSTRUCT | CONSOLE, cpus=cpus, endowment=3, period=100)
    print("PASS no root bypass, invalid board endowments and grant periods refused")

    waiting = boot(mode, "audit", 0, 50, CONSOLE, mode == "tcg", cpus)
    assert waiting == "waiting for initial timer\n"
    if mode == "tcg":
        trace = (BUILD / "audit.trace").read_text()
        assert "[IRQ]" in trace and "[SVC]" not in trace
    print("PASS the initial actor itself is preemptible")

    output = boot(mode, "audit", 2, 250, CONSTRUCT | CONSOLE, mode == "tcg", cpus)
    print(output, end="")
    assert len(output.splitlines()) == 5 and output.count("PASS ") == 5
    if mode == "tcg":
        trace = (BUILD / "audit.trace").read_text()
        assert trace.count("[Data Abort]") == 1 and "FAR 0x400d0018" in trace
        assert "[IRQ]" in trace
        print("PASS EL0 trap trace, missing device mapping and timer interrupt")

    schedule(mode, 2, 100, cpus)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=["hvf", "tcg"], nargs="?", default="hvf")
    group = parser.add_mutually_exclusive_group()
    parser.add_argument("--cpus", type=int, choices=range(4, 37), default=4)
    group.add_argument("--parallel", action="store_true", help="verify overlapping remote turns")
    group.add_argument("--check", action="store_true", help="run all boot and delegation tests")
    group.add_argument("--schedule", action="store_true", help="run the initial actor, scheduler and worker")
    parser.add_argument("--spare", type=int, choices=range(8), default=2)
    parser.add_argument("--ms", type=int, default=100)
    group.add_argument("--no-create", action="store_true", help="grant only the console to the first actor")
    args = parser.parse_args()
    if not 1 <= args.ms <= 1000:
        parser.error("choose 1..1000 ms")
    if args.parallel:
        output = boot(args.mode, "parallel", 3, 250, CONSTRUCT | CONSOLE, cpus=args.cpus)
        print(output, end="")
        assert f"online={args.cpus}\nPEs 1 2 {args.cpus - 1}" in output and output.count("PASS ") == 2
    elif args.check:
        check(args.mode, args.cpus)
    elif args.schedule:
        if args.spare < 2 or args.ms < 25:
            parser.error("the scheduling demo needs two spare contexts and time for the 12.5 ms timeout test")
        schedule(args.mode, args.spare, args.ms, args.cpus)
    else:
        rights = CONSOLE if args.no_create else CONSOLE | CONSTRUCT
        print(boot(args.mode, "chain", args.spare, args.ms, rights, cpus=args.cpus), end="")
