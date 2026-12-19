"""Check a four-vCPU guest with the same EL1 image across all policies."""
import argparse
from collections import Counter
from pathlib import Path
import re
from statistics import median
import subprocess

OUT = Path(__file__).resolve().parents[1] / "build/inversion"
# Each nibble names a dispatch. 1..3 are compiler payers, 4 is the competitor.
ORDER = dict(plain=0x114123, inherit=0x111243, moved=0x111342, low=0x114123,
             drop=0x111412, retain=0x111124, late=0x11142, latecut=0x111224)
DELAYED = {"late", "latecut"}
WITHDRAW = {"drop", "retain"} | DELAYED


def trace_file(case):
    return OUT / (f"{case}.log" if case in WITHDRAW else "trace.log")


def check_trace(case):
    extra = int(case in WITHDRAW)
    delayed = int(case in DELAYED)
    timer = int(case == "latecut")
    log = trace_file(case).read_text()
    dis = (OUT / f"{case}.dis").read_text()
    addr = {name: int(pc, 16) for pc, name in re.findall(
        r"^([0-9a-f]+) <(\w+)>:", dis, re.M)}
    pcs = Counter(int(pc, 16) for pc in re.findall(
        r"Exception return from AArch64 EL1 to AArch64 EL0 PC (0x\w+)", log))
    for name, count in dict(scheduler=1, client=3, spare=3, received=3, compiler=1,
                            cut=1, refused=1, receive_next=2-extra, other=1, withdrawn=extra,
                            reconsider=len(f"{ORDER[case]:x}")-2).items():
        if pcs[addr[name]] != count:
            raise RuntimeError(f"unexpected exception returns to {name}: {pcs}")
    if (re.findall(r"\[IRQ\] on CPU (\d+)", log) != ["0"] * (1+extra+timer)
            or log.count("handled as PSCI call") != 4
            or set(re.findall(r"\[SVC\] on CPU (\d+)", log)) != set("0123")):
        raise RuntimeError("unexpected CPU activity")
    # Each successful run reaches the loop once after the voluntary yield,
    # then once per IRQ. Delayed runs also resume after unmasking the SGI.
    # The reconsider count above excludes a scheduler return on a stale IRQ.
    base = addr["build_loop"]
    if sum(pcs[base+i] for i in (0, 4, 8)) != 2+extra+delayed+timer:
        raise RuntimeError("wrong number of resumes inside the build loop")


def boot(engine, case, tracing=False):
    args = ["qemu-system-aarch64", "-machine", "virt,gic-version=3", "-smp", "4",
            "-cpu", "host" if engine == "hvf" else "cortex-a53", "-accel", engine,
            "-m", "1G", "-nodefaults", "-display", "none", "-nic", "none",
            "-no-reboot", "-serial", "stdio", "-kernel", str(OUT / f"{case}.img")]
    if tracing:
        args += ["-d", "int", "-D", str(trace_file(case))]
    result = subprocess.run(args, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                            check=True, timeout=5, text=True)
    words = [int(v, 16) for v in result.stdout.splitlines()]
    if len(words) != 89:
        raise RuntimeError(f"incomplete report {words}")
    starts, words, events, epochs = words[:6], words[6:63], words[63:73], words[73:]
    (epoch, active, pending, tag, at_irq, received, interrupted, remaining, offset,
     release, deadline, preserved, control, second_cut, checked, milestone) = epochs
    third, request, commit, sgi, scheduler, mask, holder, before, after, pc = events
    canceled = case in WITHDRAW
    delayed = case in DELAYED
    timed = case == "latecut"
    count = len(f"{ORDER[case]:x}")
    if (epoch, active, pending) != (count, 0, 0) or any(starts[count:]):
        raise RuntimeError(f"{case}: bad dispatch epochs or pending notice {epochs}")
    starts = starts[:count]
    if third != starts[2]:
        raise RuntimeError(f"{case}: bad fixture gate")
    if delayed:
        if not (third < request <= commit < release <= received <= checked
                and (tag, at_irq, interrupted) == (3, 4 if timed else 5, 2)
                and 0 < remaining <= milestone == 0x800000 - 256
                and offset in (0, 4, 8) and control == 1 and preserved == deadline
                and checked < deadline and bool(second_cut) == timed
                and not any((sgi, scheduler, mask, holder, after, pc))):
            raise RuntimeError(f"{case}: stale IRQ crossed a boundary {events}, {epochs}")
        if timed and not (starts[3] < release and deadline <= second_cut < starts[4]):
            raise RuntimeError(f"{case}: client 2 lost its timer")
    elif canceled:
        if (tag, at_irq, received, checked) != (3, 3, sgi, 0):
            raise RuntimeError(f"{case}: expected a current notice {epochs}")
        if not (third < request <= commit <= sgi <= scheduler <= starts[3]
                and (mask, holder) == (3, 1) and 0 < after < before
                and pc in (0, 4, 8)):
            raise RuntimeError(f"{case}: expected a mid-build SGI and refreshed snapshot {events}")
    elif any(events[1:7] + events[8:]) or tag or received:
        raise RuntimeError(f"{case}: unexpected withdrawal {events}")
    gate, hz, owner, order, rejected, irq, cut, medium, last = words[:9]
    if (hz == 0 or order != ORDER[case] or (owner, rejected, irq) != (0, 1, 1+timed)
            or medium < hz//125):
        raise RuntimeError(f"{case}: bad scheduling report {words[:9]}")
    entries = {}
    for i in range(1, 4):
        offset = 9 + (i-1)*16
        row = words[offset:offset+16]
        (key, available, held, spent, wakes, identity, used, _, state, answer,
         posted, first, finish, batches, withdrawn, cpu) = row
        if canceled and i == 3:
            if not ((key, available, held, spent, wakes, identity, used, state, answer,
                     first, withdrawn, cpu) == (1, hz//4, 0, 0, 1, 3, 0, 3, 0, 0, 1, 3)
                    and batches > 0 and gate <= posted < third and commit <= finish):
                raise RuntimeError(f"{case}: bad cancellation {row}")
            # Settlement follows SGI generation on CPU 3. Verify the SGI
            # was already sent before CPU 1's build replied on CPU 0.
            if delayed and finish >= build_done:
                raise RuntimeError(f"{case}: cancellation missed the build")
            continue
        n = 0x800000 if i == 1 or delayed else 1024
        if ((key, held, wakes, identity, state, cpu) != (1, 0, 1, i, 3, i)
                or withdrawn or available + spent != hz//4 or used != spent or spent <= 0
                or not (0 < posted <= first < finish and 0 < batches)
                or answer != i + 17 + n*(n+1)//2):
            raise RuntimeError(f"{case}: bad account or reply {row}")
        if i == 1:
            if not (first < gate <= cut < finish and cut-gate >= hz//1000):
                raise RuntimeError(f"missing mid-handler preemption {row}, {gate}, {cut}")
            build_done = finish
        elif not (gate <= posted < build_done <= first and spent <= finish-first):
            raise RuntimeError(f"{case}: charged while waiting or wrong arrival {row}")
        entries[i] = (posted, first, finish, spent, batches)
    if delayed:
        _, start2, done2, _, _ = entries[2]
        if not (build_done <= start2 < release <= received <= checked < done2):
            raise RuntimeError(f"{case}: IRQ did not interrupt client 2")
    # Reconstruct the charge of each client from the dispatch timestamps,
    # the voluntary yield, the hardware IRQ and each reply. No waiting ticks.
    dispatches = [int(i) for i in f"{order:x}"]
    if last != starts[-1] or sorted(starts) != starts or cut-starts[1] < hz//1000:
        raise RuntimeError("invalid dispatch timeline")
    for i, (_, first, finish, spent, _) in entries.items():
        slices = [tick for tick, job in zip(starts, dispatches) if job == i]
        if i == 1:
            ends = [gate, cut] + ([sgi] if canceled and not delayed else []) + [finish]
        else:
            ends = ([second_cut] if timed and i == 2 else []) + [finish]
        if (first > slices[0] or len(slices) != len(ends)
                or spent != sum(b-a for a,b in zip(slices, ends))):
            raise RuntimeError(f"{case}: incorrect attribution to {i}: {slices}, {ends}, {spent}")
    if tracing:
        check_trace(case)
    if delayed:
        return ((received-commit)*1e6/hz, (checked-received)*1e6/hz,
                (second_cut-deadline)*1e6/hz if timed else 0)
    if canceled:
        # Cross-CPU elapsed times from entry of the successful withdrawal syscall.
        return tuple((stamp-request)*1e6/hz for stamp in (commit, sgi, scheduler, starts[3]))
    # Time from caller trap to compiler reply trap. Remote rescheduling is separate.
    posted, first, finish, spent, _ = entries[3 if case == "moved" else 2]
    return ((finish-posted)*1000/hz, spent*1e6/hz, entries[1][3]*1000/hz,
            medium*1000/hz, sum(row[4] for row in entries.values()),
            int(all(entries[i][0] <= cut for i in (2, 3))))


if __name__ == "__main__":
    p = argparse.ArgumentParser()
    p.add_argument("engine", choices=("tcg", "hvf"))
    p.add_argument("--runs", type=int, default=1)
    args = p.parse_args()
    if args.runs < 1:
        p.error("--runs must be positive")
    images = [(OUT / f"{case}.img").read_bytes() for case in ORDER]
    # Permit only the two EL0 scheduler settings and the cancellation flag.
    if len({img[:12288] + img[12296:12300] + img[12304:] for img in images}) != 1:
        raise RuntimeError("images differ outside EL0 settings")
    if args.engine == "tcg":
        for case in ("inherit", "drop", "retain", "late", "latecut"):
            boot(args.engine, case, tracing=True)
        print("TCG interrupt and resume trace passed")
    rows = {case: [] for case in ORDER}
    for run in range(args.runs):
        for case in (ORDER if run % 2 == 0 else reversed(ORDER)):
            rows[case].append(boot(args.engine, case))
    for case, values in rows.items():
        if case in DELAYED:
            delay, handler, timer = zip(*values)
            print(f"{case:8} {len(values)} boots, order {ORDER[case]:x}, "
                  f"median us from withdrawal to IRQ {median(delay):.3f}, "
                  f"IRQ sample interval {median(handler):.3f}, original deadline preserved"
                  + (f", timer IRQ lag {median(timer):.3f} us" if case == "latecut" else ""))
            continue
        if case in WITHDRAW:
            commit, sgi, policy, dispatch = zip(*values)
            print(f"{case:8} {len(values)} boots, order {ORDER[case]:x}, "
                  f"median us from cancellation trap: claim {median(commit):.3f}, "
                  f"IRQ {median(sgi):.3f}, EL0 {median(policy):.3f}, "
                  f"dispatch {median(dispatch):.3f}, max dispatch {max(dispatch):.3f}")
            continue
        response, cost, build, medium, batches, early = zip(*values)
        print(f"{case:8} {len(values)} boots, order {ORDER[case]:x}, "
              f"response {median(response):.3f} ms, own charge {median(cost):.3f} us, "
              f"build {median(build):.3f} ms, medium {median(medium):.3f} ms, "
              f"side batches {median(batches):g}, both posted by IRQ {sum(early)}")
