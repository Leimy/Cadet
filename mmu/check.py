"""Positive control and expected EL0 aborts for the two mapping policies."""
import argparse
from run import boot, build

CASES = ("both stacks readable", "kernel read", "table write", "text write",
         "client reads server stack", "server reads client stack")


def check(engine):
    for mode, tests in (("shared", range(4)), ("split", range(1, 6))):
        for test in tests:
            d = build / "mmu" / mode
            trace = d / f"test{test}.log" if engine == "tcg" else None
            boot(engine, d / f"test{test}.img", trace=trace)
            if trace:
                s = trace.read_text()
                if (s.count("[Data Abort]") != int(test != 0)
                        or "handled as PSCI call" not in s):
                    raise RuntimeError(s)
            print(engine, mode, CASES[test], "allowed" if test == 0 else "blocked", flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("engine", choices=["tcg", "hvf", "vz"])
    check(parser.parse_args().engine)
