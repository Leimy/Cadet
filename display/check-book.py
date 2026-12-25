"""Cold recovery with no running display, using only private test volumes."""
import os
from pathlib import Path
import runpy
import signal
import sqlite3
import subprocess
import sys
import tempfile

from live import guest
from volume import volume
from inspect_ledger import totals

console = runpy.run_path("display/check-grants.py")["console"]


def migration(folder, mode):
    legacy = folder/"old.sqlite"
    subprocess.run(["build/storage/store","fund",legacy,"time","20","first"], check=True)
    # Simulate a closed legacy desktop with committed rows still in its WAL.
    with sqlite3.connect(legacy) as db:
        db.execute("PRAGMA journal_mode=WAL")
        db.execute("INSERT INTO funding VALUES ('time','more',10000000)")
        db.commit()
        wal = Path(str(legacy)+"-wal")
        saved = legacy.read_bytes(), wal.read_bytes()
        with guest(legacy,mode) as d:
            assert totals(d,"time")["funded"]==30_000_000
        assert saved==(legacy.read_bytes(),wal.read_bytes())
    db.close()
    disk = legacy.with_suffix(".raw")
    disk.rename(folder/"backup.raw")
    try:
        with volume(legacy):
            raise AssertionError("reimported an obsolete ledger")
    except RuntimeError as e:
        assert "missing desktop ledger" in str(e)
    assert not disk.exists()
    print("PASS committed WAL imported once, old files intact, missing disk refused")


def check(folder, mode):
    legacy = folder/"sponsors.sqlite"
    script = folder/"test.fnl"
    script.write_text("""
(local c cadet)
(assert (= :guest (. (c.where :ledger) :source) (. (c.bookkeeper) :source)))
(assert (= :desktop (. (c.resolve :user :ledger) :ledger)))
(assert (= 250 (. (c.bookkeeper) :reserve_ms)))
(assert (= :ok (. (c.deposit :desktop 500 :boot) :status)))
(assert (= :duplicate (. (c.deposit :desktop 500 :boot) :status)))
(assert (= :desktop (. (c.accounts) 1)))
(assert (not (pcall c.balance :desktop (.. (c.where) "/sponsors.sqlite"))))
(c.grant-ledger :reader :desktop [:balance])
(assert (= 500000000 (. (c.run :reader :ledger (fn [b] (b.balance))) :funded)))
(assert (not (pcall c.run :reader :ledger (fn [b] (b.deposit 1 :forbidden)))))
(assert (= :compacted (. (c.compact :ledger :desktop 1) :status)))
(local late (c.deposit :desktop 500 :boot 1))
(assert (and (= late.status :stale) (= late.outcome :committed)))
(assert (= :reclaimed (. (c.ack (c.receipt :desktop 500 :boot 1)) :status)))
(assert (= 500000000 (. (c.get :ledger :desktop) :available)))
(assert (= :funded (. (c.refuel :display :desktop 1 :tiny 2) :status)))
""")
    killed = False
    try:
        with guest(legacy, mode) as d:
            assert not any(d.remaining)
            console(folder,d,script)
            before = d.book(14)
            hz,left,grants = map(int,before.split())
            assert grants >= 1 and 0 < left <= hz//4 and before == d.book(14)
            for _ in range(10000):
                if not d.remaining[0]:
                    break
                d.space('station')
            assert not d.remaining[0] and totals(d,"desktop")["spent"]==1_000_000
            print("PASS cold guest, receipt ACK, no funded clients required, reserve", before)
            ticket = d.control("reserve desktop 2 carry e2").splitlines()[0].split()[-1]
            assert d.control("grant display desktop 200 revive e2").startswith("funded ")
            assert totals(d,"desktop")["held"] == 202_000_000
            assert d.pid > 1
            os.kill(d.pid,signal.SIGKILL)
            killed = True
    except RuntimeError as exc:
        if not killed or "display shutdown failed" not in str(exc):
            raise
    with guest(legacy,mode) as d:
        b = totals(d,"desktop")
        assert b["held"] == 2_000_000 and b["forfeited"] == 200_000_000, b
        assert d.control("grant display desktop 200 revive e2").startswith("duplicate ")
        assert not d.remaining[0]
        assert d.control("reserve desktop 2 carry e2").splitlines()[0].split()[-1] == ticket
        assert d.control(f"surrender desktop 2 {ticket} e2").startswith("returned ")
        assert d.control("grant display desktop 1 fresh e2").startswith("funded ")
    with guest(legacy,mode) as d:
        b = totals(d,"desktop")
        assert b["held"]==0 and b["forfeited"]==200_000_000
        assert b["funded"]==500_000_000==b["available"]+b["spent"]+b["forfeited"]
        assert not legacy.exists()
        print("PASS lost execution forfeited once, no replay, bearer reservation survived", b)


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(dir="/tmp") as root:
        mode = sys.argv[1] if len(sys.argv)>1 else 'hvf'
        migration(Path(root),mode)
        check(Path(root),mode)
