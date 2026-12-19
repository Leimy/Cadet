"""Rotate configurations and alternate boot order to reduce timing bias."""
import argparse
from statistics import median
from ipc.check import check_trace
from run import boot, build

MODES = ("off", "shared", "split")


def run(engine, n):
    root = build / "mmu"
    samples = {mode: [] for mode in MODES}
    for mode in MODES:
        d = root / mode
        trace = d / "trace.log" if engine == "tcg" else None
        boot(engine, d / "probe.img", trace=trace)
        if trace:
            check_trace(trace.read_text(), (d / "probe.dis").read_text())
    for i in range(n):
        for mode in MODES[i % 3:] + MODES[:i % 3]:
            d = root / mode
            order = ("probe", "million") if i % 2 == 0 else ("million", "probe")
            times = {name: boot(engine, d / (name + ".img")) for name in order}
            ns = (times["million"] - times["probe"]) * 1e6 / 999998
            samples[mode].append(ns)
            print(f"{engine} {i+1} {mode} {times['probe']:.3f} {times['million']:.3f} ms {ns:.2f} ns", flush=True)
    for mode in MODES:
        print(f"{mode} median {median(samples[mode]):.2f} ns")
    for a,b in zip(MODES, MODES[1:]):
        print(f"{b} - {a} median paired delta {median(y-x for x,y in zip(samples[a], samples[b])):+.2f} ns")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("engine", choices=["tcg", "hvf", "vz"])
    parser.add_argument("--pairs", type=int, default=6)
    args = parser.parse_args()
    run(args.engine, args.pairs)
