"""Two new consoles per ledger. Only the durable ledger crosses a reboot."""
from concurrent.futures import ThreadPoolExecutor
import os
from pathlib import Path
import shutil
import sqlite3
import subprocess
import sys
import tempfile


def inspect(path, guest, phase):
    if guest:
        raw = path.read_bytes()
        assert raw[1572864:1572864+512] == bytes(512), "active rollback journal"
        path = path.with_name("inspect.db")
        path.write_bytes(raw[1048576+512:1572864])
    table, key, epochs = (("deposits", "payer", "epochs") if guest else
                          ("funding", "sponsor", "display_epochs"))
    db = sqlite3.connect(f"file:{path}?mode=ro", uri=True)
    try:
        assert db.execute("PRAGMA integrity_check").fetchone() == ("ok",)
        assert db.execute(f"SELECT ref,ns FROM {table} WHERE {key}='other'").fetchall() == [
            ("friday", 7_000_000)]
        rows = db.execute(f"SELECT ref,ns FROM {table} WHERE {key}='time' ORDER BY ref").fetchall()
        expected = [("", 100_000_000), ("friday", 40_000_000)] if phase=="start" else [("", 140_000_000)]
        assert rows == expected, rows
        assert db.execute(f"SELECT epoch FROM {epochs} WHERE {key}='time'").fetchone() == (
            2 if phase=="start" else 3,)
    finally:
        db.close()


def rollback(path):
    # Abort between folding the names and storing the new generation.
    with sqlite3.connect(path) as db:
        db.execute("""CREATE TRIGGER stop_cut BEFORE UPDATE ON display_epochs
                      BEGIN SELECT raise(ABORT, 'interrupted cut'); END""")
    attempt = subprocess.run(["build/storage/store", "compact", path, "time", "2"],
                             capture_output=True, text=True)
    assert attempt.returncode and "interrupted cut" in attempt.stderr, attempt
    with sqlite3.connect(path) as db:
        db.execute("DROP TRIGGER stop_cut")
    inspect(path, False, "start")
    print("PASS failed hosted compaction preserved the names, total and generation")


def race(path):
    def submit(epoch):
        return subprocess.check_output(["build/storage/store", "fund", path, "time", "100",
                                        "friday", "--receipt", str(epoch)], text=True).split()[0]
    with ThreadPoolExecutor(4) as pool:
        results = sorted(pool.map(submit, [3, 1, 3, 2]))
    assert results == ["status=duplicate", "status=ok", "status=stale", "status=stale"], results
    with sqlite3.connect(path) as db:
        assert db.execute("SELECT funded_ns FROM balances WHERE sponsor='time'").fetchone() == (240_000_000,)
    print("PASS four hosted writers, one new credit, two old generations refused")


if __name__ == "__main__":
    os.chdir(Path(__file__).resolve().parents[1])
    mode = sys.argv[1] if len(sys.argv)>1 else "hvf"
    with tempfile.TemporaryDirectory(prefix="cadet-deposits-") as tmp:
        for backend in ("host", "sql"):
            guest = backend=="sql"
            for phase in ("start", "reopen"):
                work = Path(tmp)/(backend+"-"+phase)
                work.mkdir()
                ledger = work/("sqlite.raw" if guest else "sponsors.sqlite")
                if phase=="reopen":
                    shutil.copyfile(saved, ledger)
                subprocess.run(["build/spaces/cadet", work, "spaces/deposits.fnl"], check=True,
                               timeout=40, env=dict(os.environ, BOOK=backend, CADET_PHASE=phase,
                                                    CADET_ACCEL=mode))
                if guest:
                    assert not (work/"sponsors.sqlite").exists()
                assert not (work/"ledger").exists()
                inspect(ledger, guest, phase)
                if not guest and phase=="start":
                    rollback(ledger)
                saved = ledger
            if not guest:
                race(ledger)
