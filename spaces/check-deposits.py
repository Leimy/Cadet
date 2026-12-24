"""Drop the reply, compact from a second client, recover from only the ledger."""
from concurrent.futures import ThreadPoolExecutor
import os
from pathlib import Path
import shutil
import socket
import sqlite3
import struct
import subprocess
import sys
import tempfile


def lose_replies(path, guest, mode):
    if guest:
        # Send a complete deposit followed by a truncated one. Only read
        # the startup message. Both deposit outcomes are lost to this client.
        client, server = socket.socketpair()
        with client, server, subprocess.Popen(
                ["build/storage/store", "sql", path, mode, "4"], stdin=server) as worker:
            server.close()
            client.settimeout(20)
            try:
                hello = client.recv(32, socket.MSG_WAITALL)
                assert struct.unpack("<4Q", hello)[3] == 4
                def credit(ref):
                    return struct.pack("<QQ41s41s6xQ56x", 20, 100, b"lost", ref, 1)
                client.sendall(credit(b"friday") + credit(b"tuesday")[:-1])
                client.shutdown(socket.SHUT_WR)
                assert worker.wait(timeout=20)==0
            finally:
                if worker.poll() is None:
                    worker.terminate()
    else:
        # Leave the reply in an unread pipe, then force the other
        # transaction to abort before the INSERT can take effect.
        def submit(ref):
            return ["build/storage/store", "fund", path, "lost", "100", ref, "--receipt", "1"]
        with subprocess.Popen(submit("friday"), stdout=subprocess.PIPE) as worker:
            assert worker.wait(timeout=10)==0
        with sqlite3.connect(path) as db:
            db.execute("""CREATE TRIGGER stop_credit BEFORE INSERT ON funding
                          WHEN NEW.ref='tuesday' BEGIN SELECT raise(ABORT, 'lost credit'); END""")
        r = subprocess.run(submit("tuesday"), stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
        assert r.returncode and b"lost credit" in r.stderr
        with sqlite3.connect(path) as db:
            db.execute("DROP TRIGGER stop_credit")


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
        # One marker for each complete cut and no copy of an opening balance.
        receipts = db.execute("SELECT epoch,ref,ns FROM deposit_receipts "
                              "WHERE sponsor='time' ORDER BY epoch,ref").fetchall()
        expected = [(1, "", 0), (1, "friday", 100_000_000), (2, "", 0), (2, "friday", 40_000_000)]
        assert receipts == (expected[:2] if phase=="start" else expected), receipts
        lost = db.execute("SELECT epoch,ref,ns FROM deposit_receipts "
                          "WHERE sponsor='lost' ORDER BY epoch,ref").fetchall()
        assert lost == (expected if phase=="start" else expected[2:]), lost
    finally:
        db.close()


def legacy(path):
    # An older ledger kept the total but no receipt marker. Even an
    # identical live occupant cannot answer for the closed generation.
    with sqlite3.connect(path) as db:
        db.executescript("""
            CREATE TABLE display_epochs(sponsor TEXT PRIMARY KEY,epoch INTEGER);
            CREATE TABLE funding(sponsor TEXT,ref TEXT,ns INTEGER,PRIMARY KEY(sponsor,ref));
            INSERT INTO display_epochs VALUES('time',2);
            INSERT INTO funding VALUES('time','',100000000),('time','friday',100000000);
        """)
    before = path.read_bytes()
    for epoch, outcome in [(1, "unknown"), (2, "committed")]:
        reply = subprocess.check_output(["build/storage/store", "receipt", path, "time", "100",
                                         "friday", str(epoch)], text=True)
        assert f"outcome={outcome}" in reply, reply
    assert path.read_bytes()==before
    print("PASS legacy lookup returned unknown without modifying the database")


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
        legacy(Path(tmp)/"legacy.sqlite")
        for backend in ("host", "sql"):
            guest = backend=="sql"
            for phase in ("start", "reopen"):
                work = Path(tmp)/(backend+"-"+phase)
                work.mkdir()
                ledger = work/("sqlite.raw" if guest else "sponsors.sqlite")
                if phase=="reopen":
                    shutil.copyfile(saved, ledger)
                else:
                    lose_replies(ledger, guest, mode)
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
