"""Check per-CPU CAS histories, IRQ delivery, time accounting and C/C++ returns."""
import argparse
from collections import Counter
from pathlib import Path
import re
import subprocess

OUT = Path(__file__).resolve().parents[1] / "build/coalesce"
CASES = ("merge", "during", "after", "open")
REV = 1 << 40
BELL = 1 << 24


def require(ok, data):
    if not ok:
        raise RuntimeError(data)


def trace(case, irqs, retries):
    log = (OUT / f"{case}.log").read_text()
    dis = (OUT / f"{case}.dis").read_text()
    addr = {name: int(pc, 16) for pc, name in re.findall(
        r"^([0-9a-f]+) <(\w+)>:", dis, re.M)}
    pcs = Counter(int(pc, 16) for pc in re.findall(
        r"Exception return from AArch64 EL1 to AArch64 EL0 PC (0x\w+)", log))
    require(re.findall(r"\[IRQ\] on CPU (\d+)", log) == ["0"] * irqs, case)
    require(set(re.findall(r"\[SVC\] on CPU (\d+)", log)) == set("0123"), case)
    require(log.count("handled as PSCI call") == 4, case)
    for name, count in dict(scheduler=1, compiler=1, client=3, spare=3, other=1).items():
        require(pcs[addr[name]] == count, (case, name, pcs))
    # Each veneer contains mov x8, svc, ret. Count actual EL0 returns.
    for name, count in dict(dispatch=3+irqs+retries, call=3, withdraw_call=10,
                            yield_slice=1).items():
        require(pcs[addr[name]+8] == count, (case, name, pcs))


def boot(engine, case, tracing=False):
    args = ["qemu-system-aarch64", "-machine", "virt,gic-version=3", "-smp", "4",
            "-cpu", "host" if engine == "hvf" else "cortex-a53", "-accel", engine,
            "-m", "1G", "-nodefaults", "-display", "none", "-nic", "none",
            "-no-reboot", "-serial", "stdio", "-kernel", str(OUT / f"{case}.img")]
    if tracing:
        args += ["-d", "int", "-D", str(OUT / f"{case}.log")]
    raw = subprocess.run(args, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                         check=True, timeout=4, text=True)
    w = [int(v, 16) for v in raw.stdout.splitlines()]
    require(len(w) == 100, (case, w))
    hz, owner, order, retries, irqs, _, other, last = w[:8]
    final, mode, gate, release, target, a, b, seen, current, job, irq1, irq2 = w[56:68]
    require((mode, owner) == (CASES.index(case)+1, 0) and hz > 0, w[:8])
    require(irqs in (1, 2) and retries <= 1, w[:8])
    require(order == (0x1141 if irqs == 1 else 0x11141), w[:8])
    # Three offers, two cancellations, paired starts/stops for all slices.
    jobs = [int(x) for x in f"{order:x}"]
    require(final == ((5 + 2*len(jobs))*REV | len(jobs) << 8), hex(final))
    require(0 < gate < target < last and release, w[56:68])
    require(irq1 >> 40 in (7, 8) and (irq1 >> 24) % 65536 == 2, hex(irq1))
    require(bool(irq2) == (irqs == 2), w[:8])
    if irq2:
        require(irq2 == 10*REV + 3*BELL + 0x329, hex(irq2))
    if retries:
        require((seen, current, job, irqs) == (8, 9*REV + 0x209, 1, 1), w[63:68])
    else:
        require((seen, current, job) == (0, 0, 0), w[63:68])

    changes = [w[72:80], w[80:88]]
    for i, (old, new, _, sent, entered, committed, _, _) in enumerate(changes, 2):
        bit = 1 << (i-1)
        require(old & bit and entered >= target and entered <= committed, changes)
        bell = (old >> 24) & 65535
        epoch = (old >> 8) & 65535
        running = bool(old & 32)
        expect = old + REV - bit
        if running:
            expect += (epoch - bell)*BELL
        require(new == expect and sent == int(running and not bell), changes)
    changes.sort(key=lambda row: row[0])
    first, second = changes
    require(first[0] == 6*REV + 0x22f and first[3]+second[3] == irqs, changes)
    merged = first[1] == second[0]
    if merged:
        require(irq1 == second[1] and not retries and irqs == 1, changes)
    if case == "merge":
        require(merged and a == b == first[0] and second[2] >= 1, (changes, a, b))
    if case == "during":
        require(retries == 1 and second[0] == 8*REV + 0x20d, changes)
    if case == "after":
        require(irqs == 2 and second[0] == 9*REV + 0x32d, changes)

    elapsed = Counter()
    end = 0
    for k, identity in enumerate(jobs):
        start, finish = w[88+2*k:90+2*k]
        require(end <= start < finish, w[88:])
        elapsed[identity] += finish-start
        end = finish
    require(start == last and elapsed[4] == other, w[88:])
    for i in (1, 2, 3):
        row = w[8+16*(i-1):8+16*i]
        key, available, held, spent, wakes, identity, used, _, state, answer, posted, first_run, done, _, canceled, cpu = row
        require((key, held, wakes, identity, state, cpu) == (1, 0, 1, i, 3, i), row)
        require(available+spent == hz//4 and spent == used == elapsed[i], row)
        if i == 1:
            n = 1 << 24
            require(posted <= first_run and done == end and not canceled
                    and answer == 18+n*(n+1)//2, row)
        else:
            require(canceled == 1 and not answer and not first_run
                    and gate <= posted <= target <= done, row)
    if tracing:
        trace(case, irqs, retries)
    return ("merged" if merged else "retry" if retries else "second IRQ" if irqs == 2
            else "idle update"), int((first[1] & 7) == 5)


if __name__ == "__main__":
    p = argparse.ArgumentParser()
    p.add_argument("engine", choices=("tcg", "hvf"))
    p.add_argument("--runs", type=int, default=1)
    args = p.parse_args()
    if args.runs < 1:
        p.error("--runs must be positive")
    images = [(OUT / f"{c}.img").read_bytes() for c in CASES]
    require(len({b[:12288]+b[12292:] for b in images}) == 1, "images differ outside mode")
    if args.engine == "tcg":
        for name in CASES:
            boot(args.engine, name, True)
        print("Four EL0 and IRQ traces passed")
    stats = {name: Counter() for name in CASES}
    cpu2 = Counter()
    for r in range(args.runs):
        for name in CASES if r % 2 == 0 else reversed(CASES):
            result, winner = boot(args.engine, name)
            stats[name][result] += 1
            cpu2[name] += winner
    for name in CASES:
        print(f"{name:7} {args.runs} boots {dict(stats[name])}, first CPU 2/3 "
              f"{cpu2[name]}/{args.runs-cpu2[name]}")
