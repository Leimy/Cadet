"""Disk-only reboot, publication and corruption tests. No saved collections."""
from pathlib import Path
import os
import subprocess
import sys
import tempfile


def run(root, mode, phase):
    subprocess.run(["build/spaces/cadet", root, "disk/check.fnl"], check=True, timeout=30,
                   env=dict(os.environ, CADET_ACCEL=mode, DISK_PHASE=phase))


def check(tmp, mode):
    raw = "programs.raw"
    original = tmp/"original"
    run(original, mode, "create")
    four = (original/"ack.raw").read_bytes()
    assert four == (original/raw).read_bytes()
    # No Space journals, SQLite database, executable cache or REPL state.
    cold = tmp/"new-collection"
    cold.mkdir()
    (cold/raw).write_bytes(four)
    run(cold, mode, "recover")
    five = (cold/raw).read_bytes()
    assert four != five and len(four) == len(five) == 1024*1024
    run(cold, mode, "owner")
    run(cold, mode, "conflict")

    # Simulate the interval after the data flush and before the selector
    # write, using the actual bytes from two successive guest commits.
    image = tmp/"fixture"
    image.mkdir()
    (image/raw).write_bytes(four[:512]+five[512:])
    run(image, mode, "incomplete")
    for offset in (None, 24, 16*512+128):
        image = tmp/f"damaged-{offset}"
        image.mkdir()
        bad = bytearray(five)
        if offset is None:
            bad[:512] = bytes(512)
        else:
            bad[offset] ^= 1
        (image/raw).write_bytes(bad)
        run(image, mode, "damaged")
        assert (image/raw).read_bytes()==bad


if __name__ == "__main__":
    os.chdir(Path(__file__).resolve().parents[1])
    subprocess.run(["./spaces/repl.sh","--build"],check=True)
    with tempfile.TemporaryDirectory(prefix="keel-disk-") as tmp:
        check(Path(tmp), sys.argv[1] if len(sys.argv)>1 else "hvf")
