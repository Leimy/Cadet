"""Check both the guest's accounting report and the TCG exception trace."""
import argparse
import re
import subprocess
from statistics import median
from pathlib import Path

OUT = Path(__file__).resolve().parents[1] / "build/mux"
CASES = {"normal": (1, 0), "cancel": (2, 1), "overrun": (2, 2),
         "deferred": (2, 1), "deferred-overrun": (2, 2)}


def check_trace(image):
    log = image.with_suffix(".log").read_text()
    dis = image.with_suffix(".dis").read_text()
    addr = {name: int(pc, 16) for pc, name in
            re.findall(r"^([0-9a-f]+) <(\w+)>:", dis, re.M)}
    pcs = [int(x, 16) for x in re.findall(
        r"Exception return from AArch64 EL1 to AArch64 EL0 PC (0x\w+)", log)]
    irq = [int(x, 16) for x in re.findall(r"\[IRQ\][^\[]*?with ELR (0x\w+)", log)]
    expected = ["client_a", "mux", "client_b", "mux", "worker_a"]
    if image.stem == "normal":
        expected += ["mux", "client_a"]
        loops = []
    else:
        expected += ["callback"] * 3 + ["client_a"]
        if not image.stem.startswith("deferred"):
            expected.append("cleaner")
        loops = ["busy"] + (["cleanup_busy"] if image.stem.endswith("overrun") else [])
    expected += ["mux", "worker_b", "worker_b", "mux", "mux", "client_b"]
    if image.stem.startswith("deferred"):
        expected.append("cleaner")
    starts = {addr[n]: n for n in expected}
    actors = [starts[max(a for a in starts if a <= pc)] for pc in pcs]
    if (actors != expected or pcs.count(addr["mux"]) != 1
            or "handled as PSCI call" not in log or len(irq) != len(loops)
            or any(pc - addr[name] not in (0, 4) for pc, name in zip(irq, loops))):
        raise RuntimeError(f"{image} wrong handoff or IRQ\n{log}")


def run(engine, image):
    args = ["qemu-system-aarch64", "-machine", "virt,gic-version=3",
            "-cpu", "host" if engine == "hvf" else "cortex-a53", "-accel", engine,
            "-smp", "1", "-m", "1G", "-nodefaults", "-display", "none", "-nic", "none",
            "-no-reboot", "-serial", "stdio", "-kernel", str(image)]
    if engine == "tcg":
        args += ["-d", "int", "-D", str(image.with_suffix(".log"))]
    result = subprocess.run(args, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                            check=True, timeout=4, text=True)
    if engine == "tcg":
        check_trace(image)
    (hz, reserve, raw, paid, refund, a_before, a_after, b_parked, b_final,
     outcome, cleanup, held, b_after, latency, b_cleanup, deferred) = map(
        lambda s: int(s, 16), result.stdout.splitlines())
    if not ((outcome, cleanup) == CASES[image.stem] and held == 0
            and deferred == int(image.stem.startswith("deferred"))
            and b_cleanup == (0 if not cleanup else b_final if deferred else b_after)
            and latency > 0 and (deferred or latency >= raw)
            and reserve == hz // 200 > 0 and paid == min(raw, reserve)
            and paid + refund == reserve and a_after == a_before + refund
            and 0 < b_final < b_after == b_parked < 2**40
            and (raw == 0, 0 < raw < reserve, raw >= reserve)[cleanup]):
        raise RuntimeError(f"{image} accounting failure\n{result.stdout}")
    timings = tuple(ticks * 1e6 / hz for ticks in (raw, paid, refund, latency))
    return (*timings, b_parked - b_after)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("engine", choices=("hvf", "tcg"))
    parser.add_argument("--runs", type=int, default=1)
    options = parser.parse_args()
    if options.runs < 1:
        parser.error("--runs must be positive")
    for mode in ("shared", "split"):
        samples = {name: [] for name in CASES}
        for i in range(options.runs):
            for name in (list(CASES) if i % 2 == 0 else reversed(list(CASES))):
                samples[name].append(run(options.engine, OUT / mode / (name + ".img")))
        print(f"{options.engine} {mode} medians of {options.runs} runs (us)")
        for name, rows in samples.items():
            raw, paid, refund, latency, debit = map(median, zip(*rows))
            print(f"{name:16} PASS  elapsed {raw:9.3f}  paid {paid:8.3f}  "
                  f"refund {refund:8.3f}  B debit {debit:g} ticks  B latency {latency:9.3f}")
