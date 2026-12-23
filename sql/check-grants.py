"""Crash only disposable QEMU guests at the two private ledger commit boundaries."""
import os
from pathlib import Path
import selectors
import signal
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]


def crash_profile(path):
    # Only this harness sees the test issuer. Never replace the normal board.
    (path/"build/sql").mkdir(parents=True)
    for name in ("spaces", "disk", "sql", "build/disk", "build/storage", "build/policy",
                 "build/sql/start.elf", "build/sql/engine.elf"):
        (path/name).symlink_to(ROOT/name)
    (path/"build/sql/board.img").symlink_to(ROOT/"build/sql/barrier.img")


def boot(tmp, mode, phase, disk=None):
    work = tmp/phase
    work.mkdir()
    raw = work/"sqlite.raw"
    if disk is not None:
        raw.write_bytes(disk)
    crash = phase in ("prepared", "claimed", "direct")
    with subprocess.Popen([ROOT/"build/spaces/cadet", work, "sql/grants.fnl"],
                          cwd=tmp/"fault" if crash else ROOT, text=True,
                          env=dict(os.environ, CADET_ACCEL=mode, GRANT_PHASE=phase),
                          stdin=subprocess.PIPE, stdout=subprocess.PIPE if crash else None) as shell:
        try:
            if crash:
                with selectors.DefaultSelector() as poll:
                    poll.register(shell.stdout, selectors.EVENT_READ)
                    assert poll.select(20), "no committed grant marker"
                    line = shell.stdout.readline().split()
                expected = "claimed" if phase == "claimed" else "prepared"
                assert len(line)==3 and line[0]=="kill-guest" and line[2]==expected, line
                pid = int(line[1])
                assert pid>1 and shell.poll() is None
                before = raw.read_bytes()
                assert before[1048576+512:1048576+528] == b"SQLite format 3\0"
                assert before[1572864:1572864+512] == bytes(512), "journal still live"
                os.kill(pid, signal.SIGKILL)
                shell.stdin.write("killed\n")
                shell.stdin.flush()
            assert shell.wait(timeout=25)==0, phase
        finally:
            if shell.poll() is None:
                shell.kill()
    assert not (work/"sponsors.sqlite").exists()
    result = raw.read_bytes()
    if crash:
        assert result == before
        print(f"PASS killed guest {pid} after {expected} commit with zero recipient credit", flush=True)
    return result


if __name__ == "__main__":
    os.chdir(ROOT)
    mode = sys.argv[1] if len(sys.argv)>1 else "hvf"
    subprocess.run(["./spaces/repl.sh", "--build"], check=True)
    subprocess.run(["./net/stack-build.sh", "--grant-barrier"], check=True)
    with tempfile.TemporaryDirectory(prefix="cadet-grants-") as tmp:
        root = Path(tmp)
        crash_profile(root/"fault")
        saved = boot(root, mode, "prepared")
        settled = boot(root, mode, "recover", saved)
        boot(root, mode, "reuse", settled)
        boot(root, mode, "retry", boot(root, mode, "direct"))
        boot(root, mode, "uncertain", boot(root, mode, "claimed"))
