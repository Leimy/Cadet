"""Exercise all three EL0 frames and verify the actual interrupted PC."""
import argparse
import re
from statistics import median

from run import boot, build


def check_trace(d, name):
    log = (d / f"{name}.log").read_text()
    dis = (d / f"{name}.dis").read_text()
    addr = {label: int(pc, 16) for pc, label in
            re.findall(r"^([0-9a-f]+) <(\w+)>:", dis, re.M)}
    expected = ["client", "mux", "compiler"]
    if name == "probe":
        expected += ["mux_result", "received", "mux_next", "compiler_next",
                     "mux_result", "received"]
    else:
        if name == "manual":
            expected += ["cancel_handler", "refused", "stale_cancel"]
        expected += ["canceled", "mux", "compiler", "inner_rejected", "mux_result",
                     "outer_rejected", "received", "mux_next", "compiler_next",
                     "mux_result", "outer_rejected", "received"]
    pcs = [int(x, 16) for x in re.findall(
        r"Exception return from AArch64 EL1 to AArch64 EL0 PC (0x\w+)", log)]
    irq = re.findall(r"\[IRQ\][^\[]*?with ELR (0x\w+)", log)
    if (pcs != [addr[k] for k in expected] or "handled as PSCI call" not in log
            or log.count("[IRQ]") != int(name != "probe")):
        raise RuntimeError(log)
    if name != "probe" and (len(irq) != 1 or int(irq[0], 16) - addr["busy"] not in (0, 4)):
        raise RuntimeError("IRQ outside compiler loop")
    print(" -> ".join(expected))


def check(engine, d):
    # The IRQ fixture uses QEMU virt's distributor and redistributor addresses.
    tests = ("probe",) if engine == "vz" else ("probe", "cancel", "manual")
    for name in tests:
        trace = d / f"{name}.log" if engine == "tcg" else None
        boot(engine, d / f"{name}.img", trace=trace, gic_v3=name != "probe")
        if trace:
            check_trace(d, name)
        print(engine, d.name, name, "passed", flush=True)


def bench(engine, mode, pairs):
    d = build / "nested" / mode
    check(engine, d)
    if not pairs:
        return
    results = []
    for i in range(pairs):
        order = ("probe", "million") if i % 2 == 0 else ("million", "probe")
        ms = {name: boot(engine, d / (name + ".img")) for name in order}
        ns = (ms["million"] - ms["probe"]) * 1e6 / 999998
        results.append(ns)
        print(f"{mode} {i+1} {ms['probe']:.3f} {ms['million']:.3f} ms {ns:.2f} ns")
    print(engine, mode, "median ns per nested call and reply", round(median(results), 2))


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("engine", choices=["tcg", "hvf", "vz"])
    parser.add_argument("--pairs", type=int, default=0)
    args = parser.parse_args()
    for mode in ("shared", "split"):
        bench(args.engine, mode, args.pairs)
