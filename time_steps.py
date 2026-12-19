"""Compare two builds of the same nine transitions with alternating launch order."""
import argparse
from statistics import median

from run import boot, build


def compare(engine):
    cases = {"value": build, "inout": build / "inout"}
    samples = {key: [] for key in cases}
    for path in cases.values():
        boot(engine, path / "probe.img")
    for pair in range(6):
        for key in reversed(cases) if pair % 2 else cases:
            start = boot(engine, cases[key] / "probe.img")
            long = boot(engine, build / "inout" / (key + ".img"))
            samples[key].append(long - start)
            print(f"{key:5}   short {start:7.2f}   long {long:7.2f}   delta {long-start:7.2f} ms")
    old, new = (median(samples[k]) for k in cases)
    print(f"{engine}: median {old:.2f} vs {new:.2f} ms, {(old-new)/old:.1%} less time")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("engine", choices=["hvf", "vz", "tcg"])
    compare(parser.parse_args().engine)
