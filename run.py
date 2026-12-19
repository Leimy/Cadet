"""Time direct boot to guest power-off. Only success executes SYSTEM_OFF."""
import argparse
import os
from pathlib import Path
import statistics
import subprocess
import time

build = Path(__file__).resolve().parent / "build"


def boot(engine, image, *, trace=None, gic_v3=False):
    if engine == "vz":
        launcher = os.environ.get("NINE_VZ", str(Path.home() / "srcs/9vz/9vz"))
        cmd = [launcher, "-nonet", "-cpus", "1", "-mem", "1"]
    else:
        cmd = ["qemu-system-aarch64", "-machine", "virt,gic-version=3" if gic_v3 else "virt",
               "-cpu", "host" if engine == "hvf" else "cortex-a53",
               "-accel", engine, "-smp", "1", "-m", "1G", "-nodefaults",
               "-display", "none", "-nic", "none", "-no-reboot"]
    if trace is not None:
        if engine != "tcg":
            raise ValueError("exception tracing requires TCG")
        cmd += ["-d", "int", "-D", str(trace)]
    start = time.perf_counter()
    result = subprocess.run(cmd + ["-kernel", str(image)], stdin=subprocess.DEVNULL,
                            capture_output=True, timeout=15)
    ms = (time.perf_counter() - start) * 1000
    if result.returncode or (engine == "vz" and b"state: stopped" not in result.stderr):
        raise RuntimeError(result.stderr.decode(errors="replace"))
    return ms


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("engine", choices=["tcg", "hvf", "vz"])
    parser.add_argument("--bench", action="store_true")
    variant = parser.add_mutually_exclusive_group()
    variant.add_argument("--ipc", action="store_true", help="run the two-context IPC probe")
    variant.add_argument("--el0", action="store_true", help="run the EL0 syscall probe")
    args = parser.parse_args()
    if args.el0:
        build = build / "el0"
    if args.ipc:
        build = build / "ipc"
    short = build / "probe.img"
    trace = build / "trace.log" if (args.el0 or args.ipc) and args.engine == "tcg" else None
    elapsed = boot(args.engine, short, trace=trace)
    if trace and args.ipc:
        from ipc.check import check_trace
        check_trace(trace.read_text(), (build / "probe.dis").read_text())
    elif trace:
        from el0.check import check_trace
        check_trace(trace.read_text())
    print(f"{args.engine}  {short.parent.name} probe passed in {elapsed:.2f} ms", flush=True)
    if args.bench:
        long = build / "million.img"
        small = 2 if args.ipc else 1
        pairs = []
        for i in range(5):
            if args.ipc and i % 2:
                b, a = boot(args.engine, long), boot(args.engine, short)
            else:
                a, b = boot(args.engine, short), boot(args.engine, long)
            pairs.append((a, b))
        for a, b in pairs:
            print(f"{small}: {a:.2f} ms    1,000,000: {b:.2f} ms")
        print("Median short, long, paired difference (ms):",
              *(round(statistics.median(v), 2) for v in
                ([a for a, b in pairs], [b for a, b in pairs], [b-a for a, b in pairs])))
        if args.ipc:
            delta = statistics.median(b - a for a, b in pairs)
            print(f"Estimated {delta * 1e6 / (1_000_000 - small):.2f} ns per additional IPC round trip")
