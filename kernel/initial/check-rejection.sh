#!/bin/sh
# Exercise both halves of the guard without changing the boot artifacts.
set -eu
cd "$(dirname "$0")/../.."
. ./env.sh
python3 -B - <<'PY'
from pathlib import Path
import subprocess
import tempfile

guard = Path("kernel/initial/check-link.py").resolve()
original = Path("build/native/initial")
with tempfile.TemporaryDirectory() as work:
    folder = Path(work) / original
    folder.mkdir(parents=True)
    names = ["entry", "machine", "grants", "regions", "memory"]
    inputs = [original / (n + ".o") for n in names]
    for obj in inputs:
        (Path(work) / obj).write_bytes(obj.read_bytes())
    def link(objects):
        subprocess.run(["aarch64-elf-ld", "-r", "-Map=probe.map", "-o", "probe.elf", *objects],
                       cwd=work, check=True)
        return subprocess.run(["python3", "-B", guard, "probe"], cwd=work,
                              capture_output=True, text=True)
    clean = link(inputs)
    assert not clean.returncode, clean
    # Use an existing user-mode object as a forbidden extra input.
    subprocess.run(["aarch64-elf-gcc", "-g", "-ffreestanding", "-c",
                    "native/clerk.c", "-o", folder / "foreign.o"], check=True)
    extra = link(inputs + [original / "foreign.o"])
    assert extra.returncode and "unexpected privileged link inputs" in extra.stderr, extra
    (folder / "foreign.o").replace(folder / "machine.o")
    disguised = link(inputs)
    assert disguised.returncode and "privileged unit must be" in disguised.stderr, disguised
    print("PASS privileged build refused both extra and renamed C objects")
PY
