"""Run fixed and externally supplied sequences without changing the base harness."""
import argparse
import csv
from pathlib import Path
from statistics import median
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from run import boot, build

root = build / "inline"
variants = ["value-plain", "inout-plain", "value-inline", "inout-inline"]


def compare(engine):
    with (root / f"{engine}.csv").open("w", newline="") as f:
        writer = csv.writer(f)
        writer.writerow(["test", "build", "round", "short_ms", "long_ms", "delta_ms"])
        for test in ("fixed", "trace"):
            samples = {v: [] for v in variants}
            for v in variants:
                boot(engine, root / test / v / "short.img")
            for i in range(6):
                for v in (variants if i % 2 == 0 else reversed(variants)):
                    path = root / test / v
                    short = boot(engine, path / "short.img")
                    long = boot(engine, path / "long.img")
                    samples[v].append(long - short)
                    writer.writerow([test, v, i+1, short, long, long-short])
                    f.flush()
            for v, times in samples.items():
                print(f"{engine} {test} {v}: {median(times):.2f} ms "
                      f"({min(times):.2f} to {max(times):.2f})", flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("engine", choices=["hvf", "vz"])
    compare(parser.parse_args().engine)
