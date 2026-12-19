"""Check actual SMP continuations, serialized calls and separate funding."""
import argparse
from collections import Counter
from pathlib import Path
import re
from statistics import median
import subprocess

OUT = Path(__file__).resolve().parents[1] / "build/passive"
ROUNDS = dict(trace=8, stress=2048, swapped=2048, exhaust=1, overrun=1)
EXPIRY = {"exhaust": 0, "overrun": 1}


def trace(case):
    log = (OUT / f"{case}.log").read_text()
    dis = (OUT / f"{case}.dis").read_text()
    addr = {name: int(pc, 16) for pc, name in re.findall(
        r"^([0-9a-f]+) <(\w+)>:", dis, re.M)}
    pcs = Counter(int(pc, 16) for pc in re.findall(
        r"Exception return from AArch64 EL1 to AArch64 EL0 PC (0x\w+)", log))
    n = ROUNDS[case]
    expected = Counter({addr["client_a"]: 1, addr["client_b"]: 1,
                        addr["bad_funding"]: 2, addr["received"]: 2*n, addr["mux"]: 1})
    if case != "exhaust":
        expected[addr["receive_next"]] = 2*n - 1
    irqs = re.findall(r"\[IRQ\] on CPU (\d+)", log)
    if (pcs != expected or log.count("handled as PSCI call") != 2
            or irqs != ([str(EXPIRY[case])] if case in EXPIRY else [])):
        raise RuntimeError(f"{case}: unexpected returns or IRQs {pcs} {irqs}")
    # Each CPU serves one call per pair as well as its own client's calls.
    for cpu in (0, 1):
        replies = n if case == "trace" or (case == "overrun" and cpu == 0) else 0
        if log.count(f"[SVC] on CPU {cpu}") != n + 2 + replies:
            raise RuntimeError(f"{case}: wrong number of CPU {cpu} calls")


def boot(engine, case):
    args = ["qemu-system-aarch64", "-machine", "virt,gic-version=3", "-smp", "2",
            "-cpu", "host" if engine == "hvf" else "cortex-a53", "-accel", engine,
            "-m", "1G", "-nodefaults", "-display", "none", "-nic", "none",
            "-no-reboot", "-serial", "stdio", "-kernel", str(OUT / f"{case}.img")]
    tracing = engine == "tcg" and case in ("trace", *EXPIRY)
    if tracing:
        args += ["-d", "int", "-D", str(OUT / f"{case}.log")]
    result = subprocess.run(args, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                            check=True, timeout=10, text=True)
    words = [int(v, 16) for v in result.stdout.splitlines()]
    n = ROUNDS[case]
    if len(words) != 16 or words[0] != words[8] or words[5] + words[13] != n:
        raise RuntimeError(f"bad race count {words}")
    samples = []
    for cpu, row in enumerate((words[:8], words[8:])):
        hz, grant, spent, available, wakes, wins, waited, held = row
        if not (hz > 0 and grant == hz // (50 if cpu == 0 else 25)
                and wakes == n and held == 0 and spent + available == 10 * hz
                and waited > 0):
            raise RuntimeError(f"{case}: bad CPU {cpu} ledger {row}")
        if case == "exhaust":
            if (wins, spent) != ((1, grant) if cpu == 0 else (0, 0)):
                raise RuntimeError(f"incorrect exhaustion settlement {row}")
        elif case == "overrun":
            if wins != 1 - cpu or not (0 < spent < grant if cpu == 0 else spent == grant):
                raise RuntimeError(f"incorrect handoff settlement {row}")
        elif not (n // 4 <= wins <= 3*n // 4 and 0 < spent < n * grant):
            raise RuntimeError(f"wrong service balance {row}")
        samples.extend((wins - n // 4, spent * 1e6 / (n*hz), waited * 1e6 / (n*hz)))
    if tracing:
        trace(case)
    return samples


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("engine", choices=("tcg", "hvf"))
    parser.add_argument("--runs", type=int, default=1)
    args = parser.parse_args()
    if args.runs < 1:
        parser.error("--runs must be positive")
    images = [(OUT / f"{name}.img").read_bytes() for name in ROUNDS]
    if len({img[:12288] + img[16384:] for img in images}) != 1:
        raise RuntimeError("kernel images differ")
    boot(args.engine, "trace")
    ex = boot(args.engine, "exhaust")
    print(f"{args.engine} trace and exhaustion passed, A spent {ex[1]:.1f} us, "
          f"B waited {ex[5]:.1f} us and spent {ex[4]:.1f} us")
    ov = boot(args.engine, "overrun")
    print(f"{args.engine} expiration after handoff passed, "
          f"A spent {ov[1]:.2f} us, B spent {ov[4]:.1f} us")
    runs = {"stress": [], "swapped": []}
    for i in range(args.runs):
        for case in (runs if i % 2 == 0 else reversed(runs)):
            runs[case].append(boot(args.engine, case))
    for case, rows in runs.items():
        a, ac, aw, b, bc, bw = zip(*rows)
        print(f"{case:8} {len(rows)*ROUNDS[case]} pairs, unforced first A/B {sum(a)}/{sum(b)}, "
              f"median per-boot mean service us {median(ac):.3f}/{median(bc):.3f}, "
              f"wait us {median(aw):.3f}/{median(bw):.3f}")
