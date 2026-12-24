"""Run the same depositors on both ledgers. Inspect actual SQLite rows between boots."""
from concurrent.futures import ThreadPoolExecutor
import os
from pathlib import Path
import sqlite3
import subprocess
import sys
import tempfile


def inspect(work, guest, phase):
    db = work / "sponsors.sqlite"
    if guest:
        assert not db.exists()
        raw = (work / "sqlite.raw").read_bytes()
        assert raw[1572864:1572864 + 512] == bytes(512), "active journal"
        db = work / "inspect.db"
        db.write_bytes(raw[1048576 + 512:1572864])
    with sqlite3.connect(f"file:{db}?mode=ro", uri=True) as con:
        assert con.execute("PRAGMA integrity_check").fetchone() == ("ok",)
        waiting = con.execute("SELECT epoch,actor FROM receipt_wait WHERE done=0").fetchall()
        kept = con.execute("SELECT epoch,ref FROM deposit_receipts ORDER BY epoch,ref").fetchall()
        if phase in ("start", "offline"):
            assert waiting == [(1, "bob")], waiting
            assert kept == [(1, ""), (1, "friday")], kept
        elif phase == "limit":
            assert len(waiting) == 33 and len(kept) == 34
        else:
            assert not kept and not con.execute("SELECT 1 FROM receipt_wait").fetchall()


def store(path, *args, fail=False):
    r = subprocess.run(["build/storage/store", args[0], path, *args[1:]],
                       capture_output=True, text=True, timeout=10)
    assert bool(r.returncode) == fail, r
    return r.stdout.split()


def interrupted_ack(path):
    # Abort the last ACK after updating the waiter, before removing evidence.
    with sqlite3.connect(path) as db:
        db.execute("""CREATE TRIGGER interrupt BEFORE DELETE ON deposit_receipts
                      BEGIN SELECT raise(ABORT,'interrupted release'); END""")
    store(path, "ack", "demo", "100", "friday", "1", "bob", "2", fail=True)
    with sqlite3.connect(path) as db:
        db.execute("DROP TRIGGER interrupt")
    inspect(path.parent, False, "offline")
    print("PASS aborted final acknowledgement rolled back")


def upgrade(path):
    with sqlite3.connect(path) as db:
        db.executescript("""
            CREATE TABLE funding(sponsor TEXT,ref TEXT,ns INTEGER,PRIMARY KEY(sponsor,ref));
            INSERT INTO funding VALUES('demo','old',10000000);
        """)
    store(path, "fund", "demo", "20", "new")
    store(path, "compact", "demo", "1")
    store(path, "ack", "demo", "20", "new", "1", "user", "2")
    assert store(path, "receipt-status", "demo", "1") == ["14", "1", "0", "0"]
    assert "outcome=committed" in store(path, "receipt", "demo", "10", "old", "1")
    store(path, "forget-receipts", "demo", "1")
    assert "outcome=unknown" in store(path, "receipt", "demo", "10", "old", "1")
    print("PASS upgrade preserved unowned legacy evidence for manual reconciliation")


def capacity(path):
    for i in range(256):
        assert store(path, "track", "demo", "1", f"item{i}", "1", f"actor{i//32}")[0] == "1"
    assert store(path, "fund", "demo", "1", "blocked", "--receipt", "1", "other")[0] == "2"
    assert store(path, "fund", "demo", "1", "item0", "--receipt", "1", "actor0")[0] == "status=ok"
    with sqlite3.connect(path) as db:
        assert db.execute("SELECT ref FROM funding").fetchall() == [("item0",)]
        assert db.execute("SELECT count(*) FROM receipt_wait").fetchone() == (256,)
    print("PASS full ledger admitted only a registered request")


def race(path):
    # The second ACK can commit either before or after the cut. No ordering
    # may strand the evidence or allow two releases of the same generation.
    with ThreadPoolExecutor(3) as pool:
        for e in range(1, 9):
            for actor in ("ada", "bob"):
                store(path, "fund", "demo", "1", "same", "--receipt", str(e), actor)
            futures = [pool.submit(store, path, "ack", "demo", "1", "same", str(e), who, "2")
                       for who in ("ada", "bob")]
            cut = pool.submit(store, path, "compact", "demo", str(e))
            codes = sorted(f.result()[0] for f in futures)
            assert codes in (["5", "5"], ["5", "6"]), codes
            cut.result()
            with sqlite3.connect(path) as db:
                assert db.execute("SELECT count(*) FROM receipt_wait").fetchone() == (0,)
                assert db.execute("SELECT count(*) FROM deposit_receipts").fetchone() == (0,)
                assert db.execute("SELECT funded_ns FROM balances").fetchone() == (e * 1_000_000,)
    print("PASS concurrent acknowledgements and cut, one credit per generation")


if __name__ == "__main__":
    os.chdir(Path(__file__).resolve().parents[1])
    mode = sys.argv[1] if len(sys.argv) > 1 else "hvf"
    with tempfile.TemporaryDirectory(prefix="cadet-acks-") as tmp:
        for backend in ("host", "sql"):
            work = Path(tmp) / backend
            work.mkdir()
            for phase in ("start", "offline", "resume", "limit", "release"):
                subprocess.run(["build/spaces/cadet", work, "spaces/acknowledge.fnl"],
                               check=True, timeout=60, env=dict(os.environ, BOOK=backend,
                               CADET_PHASE=phase, CADET_ACCEL=mode))
                inspect(work, backend == "sql", phase)
                if backend == "host" and phase == "offline":
                    interrupted_ack(work / "sponsors.sqlite")
        upgrade(Path(tmp) / "legacy.sqlite")
        race(Path(tmp) / "race.sqlite")
        capacity(Path(tmp) / "bounded.sqlite")
