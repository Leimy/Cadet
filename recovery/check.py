"""Check the protection boundary, client outcomes and maintenance fund."""
import argparse
from pathlib import Path
import re
import subprocess

OUT = Path(__file__).resolve().parents[1] / "build/recovery"
# Admitted, refused, cleanup overruns, recovery jobs, recovery overruns.
CASES = {
    "pooled": ((4, 60, 4, 4, 0), (0, 5, 0, 0, 0)),
    "split":  ((2, 62, 2, 2, 0), (5, 0, 1, 1, 0)),
    "stuck":  ((1, 63, 1, 1, 1), (5, 0, 1, 1, 0)),
    "hold":   ((1, 0, 0, 0, 0), (5, 0, 1, 1, 0)),
}


def trace(name, a, b):
    log = (OUT / f"{name}.log").read_text()
    dis = (OUT / f"{name}.dis").read_text()
    address = {key: int(pc, 16) for pc, key in
               re.findall(r"^([0-9a-f]+) <(\w+)>:", dis, re.M)}
    irq = [int(pc, 16) for pc in re.findall(r"\[IRQ\][^\[]*?with ELR (0x\w+)", log)]
    resumes = [int(pc, 16) for pc in re.findall(
        r"Exception return from AArch64 EL1 to AArch64 EL0 PC (0x\w+)", log)]
    loops = (["cleanup_busy"] * a[2] + ["recovery_busy"] * a[4]
             + ["cleanup_busy"] * b[2])
    if (len(irq) != len(loops) or "handled as PSCI call" not in log
            or any(pc - address[key] not in (0, 4) for pc, key in zip(irq, loops))
            or any(resumes.count(address[key]) != 1
                   for key in ("client_a", "client_b", "supervisor", "mux"))
            or resumes.count(address["job"]) != a[2] + b[2] + a[3] + b[3]):
        raise RuntimeError(f"{name} unexpected handoffs or interrupt PCs")


def check(engine, name):
    args = ["qemu-system-aarch64", "-machine", "virt,gic-version=3", "-smp", "1",
            "-cpu", "host" if engine == "hvf" else "cortex-a53", "-accel", engine,
            "-m", "1G", "-nodefaults", "-display", "none", "-nic", "none",
            "-no-reboot", "-serial", "stdio", "-kernel", str(OUT / f"{name}.img")]
    if engine == "tcg":
        args += ["-d", "int", "-D", str(OUT / f"{name}.log")]
    run = subprocess.run(args, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                         check=True, timeout=5, text=True)
    values = tuple(int(s, 16) for s in run.stdout.splitlines())
    if len(values) != 16:
        raise RuntimeError(f"{name} malformed guest report {values}")
    hz, left = values[:2]
    a, b = values[2:9], values[9:]
    grant = hz // 200
    if ((a[:5], b[:5]) != CASES[name] or grant == 0
            or any(c[5] != c[3] * grant or c[6] < c[2] * grant for c in (a, b))
            or a[5] + b[5] + left != hz // 50):
        raise RuntimeError(f"{name} unexpected accounting {values}")
    if engine == "tcg":
        trace(name, a, b)
    print(f"{engine} {name:6} PASS  A accepted {a[0]} refused {a[1]:2}  "
          f"B accepted {b[0]} refused {b[1]}  grants A/B {a[3]}/{b[3]}  "
          f"timeouts {a[4]+b[4]}  fund left {left*1000/hz:.3f} ms")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("engine", choices=("tcg", "hvf"))
    options = parser.parse_args()
    for case in CASES:
        check(options.engine, case)
