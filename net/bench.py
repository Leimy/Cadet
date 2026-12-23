#!/usr/bin/env python3
"""Compare four EL0 wake policies in a single scalable guest image."""
import csv
import math
from pathlib import Path
import resource
import statistics
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
MODES = ("500", "50", "ipi500", "ipi")
CASES = ("small", "idle", "large", "spaced")


def children_cpu():
    usage = resource.getrusage(resource.RUSAGE_CHILDREN)
    return usage.ru_utime + usage.ru_stime


def run(accel, mode, case):
    before = children_cpu()
    proc = subprocess.run(["build/net/peer", accel, "bench", mode, case],
                          cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                          text=True, timeout=15)
    cpu = children_cpu() - before
    if proc.returncode or "PASS four EL0" not in proc.stdout:
        raise RuntimeError(f"{accel} {mode} {case}\n{proc.stdout}")
    lines = proc.stdout.splitlines()
    _, duration, ipis = next(line for line in lines if line.startswith("BURST ")).split()
    rtts = [int(line.split()[1]) for line in lines if line.startswith("RTT ")]
    if len(rtts) != 32 or min(rtts) <= 0:
        raise ValueError("incomplete burst")
    idle = [None, None, None]
    if case == "idle":
        _, waits, quiet = next(line for line in lines if line.startswith("IDLE_WAITS ")).split()
        used = next((int(line.split()[1]) for line in lines if line.startswith("IDLE_CPU_NS ")), None)
        if sys.platform == "darwin" and used is None:
            raise ValueError("missing QEMU CPU measurement")
        idle = [used, int(waits), int(quiet)]
    return cpu, int(duration), int(ipis), rtts, idle


def main():
    accel = sys.argv[1] if len(sys.argv) > 1 else "hvf"
    rounds = int(sys.argv[2]) if len(sys.argv) > 2 else 8
    if len(sys.argv) > 3 or accel not in ("hvf", "tcg") or rounds < 1:
        sys.exit("usage: python3 net/bench.py [hvf|tcg] [rounds]")
    path = ROOT / "build" / "net" / accel / "bench.csv"
    path.parent.mkdir(exist_ok=True)
    data = {(mode, case): [] for mode in MODES for case in CASES}
    with path.open("w", newline="") as f:
        writer = csv.writer(f)
        writer.writerow(["round", "mode", "case", "host_cpu_s", "burst_ns", "ipis"] +
                        [f"rtt_ns_{i}" for i in range(32)] +
                        ["idle_qemu_ns", "timed_waits", "common_wfi_us"])
        for i in range(rounds):
            # Rotate modes and alternate workload order between rounds.
            j = i % len(MODES)
            for mode in MODES[j:] + MODES[:j]:
                for case in (CASES if i % 2 == 0 else CASES[::-1]):
                    cpu, duration, ipis, rtts, idle = run(accel, mode, case)
                    data[mode, case].append((cpu, duration, ipis, rtts, idle))
                    writer.writerow([i, mode, case, cpu, duration, ipis, *rtts, *idle])
                    f.flush()
            print(f"{accel} round {i+1}/{rounds}", flush=True)

    print("mode    workload    n   median ms   p95 ms   payload Mbit/s   received IPIs")
    for mode in MODES:
        for case in CASES:
            rows = data[mode, case]
            times = sorted(t / 1e6 for row in rows for t in row[3])
            p95 = times[math.ceil(len(times) * 0.95) - 1]
            size = 1472 if case == "large" else 64
            rate = size * 8000 * len(times) / sum(row[1] for row in rows)
            print(f"{mode:6}  {case:7} {len(times):5} {statistics.median(times):11.3f}"
                  f"{p95:9.3f}{rate:17.2f}{sum(row[2] for row in rows):16}")
        first = [row[3][0] / 1e6 for row in data[mode, "idle"]]
        print(f"{mode} median first echo after 900 ms idle = {statistics.median(first):.3f} ms")
        idle = [row[4] for row in data[mode, "idle"]]
        print(f"{mode} median timed waits during pause = {statistics.median(r[1] for r in idle)}")
        if idle[0][0] is not None:
            cpu = statistics.median(r[0] for r in idle) / 1e6
            value = "<0.001" if cpu < 0.001 else f"{cpu:.3f}"
            print(f"{mode} median QEMU CPU for 900 ms idle = {value} ms")
    print(path)


if __name__ == "__main__":
    main()
