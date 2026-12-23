"""Crash disposable QEMU children only. No host database opens the guest image."""
import os
from pathlib import Path
import selectors
import signal
import struct
import subprocess
import sys
import tempfile
import time


def inspect(image, phase):
    data = image.read_bytes()
    assert len(data) == 2*1024*1024
    assert data[1024*1024+512:1024*1024+528] == b"SQLite format 3\0"
    size = struct.unpack_from("<Q", data, 8)[0]
    main = data[512:512+size]
    assert main.startswith(b"SQLite format 3\0")
    half = 512*1024
    if phase == "spill":
        # Distinguish hot-journal recovery from simply losing a dirty RAM cache.
        length = struct.unpack_from("<Q", data, half+8)[0]
        journal = data[half+512:half+512+length]
        assert journal.startswith(bytes.fromhex("d9 d5 05 f9 20 a1 63 d7"))
        assert b"lost-update" in main and b"paid-before" not in main
        assert b"paid-before" in journal
    else:
        assert data[half:half+512] == bytes(512)
        assert b"paid-after!" in main and b"lost-update" not in main
    return data


def boot(root, mode, phase, disk=None):
    collection = root/phase
    collection.mkdir()
    image = collection/"sqlite.raw"
    if disk:
        image.write_bytes(disk)
    env = dict(os.environ, CADET_ACCEL=mode, SQL_PHASE=phase)
    with subprocess.Popen(["build/spaces/cadet", collection, "sql/check.fnl"],
                          env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                          text=True) as repl:
        try:
            if phase in ("spill", "commit"):
                with selectors.DefaultSelector() as poll:
                    poll.register(repl.stdout, selectors.EVENT_READ)
                    assert poll.select(20), "no guest crash point"
                    line = repl.stdout.readline().split()
                assert len(line)==2 and line[0]=="kill-guest", line
                pid = int(line[1])
                assert pid>1 and repl.poll() is None
                before = inspect(image, phase)
                os.kill(pid, signal.SIGKILL)
                # Do not close the REPL control socket until after the kill.
                time.sleep(0.1)
                repl.stdin.write("killed\n")
                repl.stdin.flush()
            assert repl.wait(timeout=25)==0, phase
        finally:
            if repl.poll() is None:
                repl.kill()
    assert not (collection/"sponsors.sqlite").exists(), "unexpected hosted ledger"
    if phase in ("budget","retire","cancel"):
        return
    if phase=="damaged":
        assert image.read_bytes()[:1024*1024]==disk[:1024*1024]
        return
    result = inspect(image, phase)
    if phase in ("spill", "commit"):
        assert result==before
        print(f"SIGKILL after {phase}, guest {pid}, raw bytes unchanged by shutdown")
    return result


def main():
    os.chdir(Path(__file__).resolve().parents[1])
    mode = sys.argv[1] if len(sys.argv)>1 else "hvf"
    subprocess.run(["./spaces/repl.sh","--build"],check=True)
    with tempfile.TemporaryDirectory(prefix="keel-sql-") as name:
        root = Path(name)
        boot(root,mode,"budget")
        print("PASS SQLite exhausted 1 ms, resumed the same query, settled both sponsors")
        boot(root,mode,"retire")
        boot(root,mode,"cancel")
        print("PASS kill settled once, kept accounting live, refused revive and recovered 42")
        hot = boot(root,mode,"spill")
        committed = boot(root,mode,"commit",hot)
        print("PASS uncommitted row on disk, rollback restored paid-before, integrity_check ok")
        boot(root,mode,"verify",committed)
        print("PASS acknowledged paid-after! survived, integrity_check ok")
        upgraded = boot(root,mode,"upgrade",committed[:1024*1024])
        assert upgraded[:1024*1024]==committed[:1024*1024]
        print("PASS existing 1 MiB database preserved, separate ledger initialized")
        damaged = bytearray(hot)
        damaged[512*1024+16] ^= 1
        boot(root,mode,"damaged",damaged)
        print("PASS corrupt journal metadata refused without changing application data")


if __name__ == "__main__":
    main()
