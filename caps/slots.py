"""Check and compare the same single-endpoint IPC workload at 8, 4 and 2 slots."""
import argparse
from statistics import median

from caps.bench import verify
from run import boot, build

SIZES = (8, 4, 2)


def root(n):
    base = build / "caps"
    return base if n == 8 else base / f"slots-{n}"


def compare(engine, mode, pairs):
    for n in SIZES:
        print(f"Checking {n} slots", flush=True)
        verify(engine, mode, root(n))
    if not pairs:
        return

    samples = {n: [] for n in SIZES}
    for i in range(pairs):
        # Balance guest launch order and rotate which capacity runs first.
        order = ("million", "probe") if i % 2 else ("probe", "million")
        k = i % len(SIZES)
        for n in SIZES[k:] + SIZES[:k]:
            d = root(n) / mode
            ms = {name: boot(engine, d / (name + ".img")) for name in order}
            ns = (ms["million"] - ms["probe"]) * 1e6 / 999998
            print(f"{engine} {mode} {i+1} {n} slots {ns:.2f} ns", flush=True)
            samples[n].append(ns)
    for n, values in samples.items():
        delta = median(x - base for x, base in zip(values, samples[8]))
        print(f"{engine} {mode} {n} slots median {median(values):.2f} ns "
              f"paired delta vs 8 {delta:+.2f} ns")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("engine", choices=["tcg", "hvf", "vz"])
    parser.add_argument("--pairs", type=int, default=0)
    args = parser.parse_args()
    if args.pairs < 0:
        parser.error("--pairs must be nonnegative")
    for mapping in ("shared", "split"):
        compare(args.engine, mapping, args.pairs)
