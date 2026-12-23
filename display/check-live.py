"""Exercise the real VM and sponsor ledger, with no Drawterm dependency."""
import os
from pathlib import Path
import sqlite3
import subprocess
import sys
import tempfile

from live import guest, raster, ACTORS, INSPECT_REQUEST, INSPECT_SIZE


def test(db, mode):
    for name in ACTORS:
        subprocess.run(["build/storage/store", "fund", db, name, "500", "initial"], check=True)
    with guest(db, mode) as d:
        assert d.control("present clock watch").startswith("ok ")
        assert d.control("present simulation watch") == "occupied"
        assert d.control("present simulation lab").startswith("ok ")
        assert d.control("grant simulation missing 1 no").startswith("unfunded ")
        def grant(i, ms, ref="first", status="funded"):
            result = d.control(f"grant {ACTORS[i]} {ACTORS[i]} {ms} {ref}")
            assert result.split()[0]==status, result
        def ticks(n):
            for _ in range(n):
                d.tick(d.sequences[0] % 86400)
        def exhaust(slot):
            for i in range(10000):
                if not d.remaining[slot] and not d.blocked:
                    print(f"PASS {ACTORS[slot]} exhausted after {i} ticks", d.sequences, d.remaining)
                    return
                ticks(1)
            raise AssertionError((slot,d.sequences,d.remaining))
        grant(0, 100)
        grant(1, 40)
        assert d.control("inspect simulation") == "refuel simulation"
        grant(2, 1)
        clock_credit = d.remaining[1]
        assert d.control("inspect simulation") == "ok\nframe frames 0 Frames issued to this surface\ngravity px/tick2 1 Downward acceleration per step"
        assert d.control("inspect simulation seconds") == d.control("inspect simulation nope") == "ok"
        assert d.remaining[1] == clock_credit
        sim_credit = d.remaining[2]
        assert d.control("inspect clock").startswith("ok\nframe frames 0 Frames issued to this surface\nseconds s ")
        assert d.control("inspect clock gravity") == d.control("inspect clock absent") == "ok"
        assert d.remaining[2] == sim_credit and d.sequences[1:] == [0, 0]
        print("PASS guest directories, guesses, separate charges and no animation during lookup")
        grant(2, 1, status="duplicate")
        grant(2, 2, status="conflict")
        grant(2, 2, "next", "active")
        ticks(2)
        first_frame = d.frames[2]
        ticks(4)
        assert all(d.frames[1:]) and d.frames[1]!=d.frames[2]
        assert all(len(b)==384*240*4 for b in d.frames[1:])
        exhaust(2)
        assert d.control("inspect simulation") == "refuel simulation"
        assert d.control("inspect clock frame").startswith("ok\nframe frames ")
        ticks(3)
        frozen = d.sequences[2], d.frames[2]
        clock = d.frames[1]
        ticks(8)
        assert (d.sequences[2], d.frames[2])==frozen and d.frames[1]!=clock
        grant(2, 1, status="duplicate")
        assert not d.remaining[2]
        grant(2, 50, "next")
        ticks(5)
        assert d.sequences[2]>frozen[0] and d.frames[2]!=frozen[1]
        continued = d.sequences[2], d.frames[2]
        assert d.control("hide simulation").startswith("ok ")
        ticks(3)
        assert "lab" not in d.views()
        balance = d.remaining[2]
        ticks(4)
        assert d.remaining[2]==balance
        print("PASS frozen simulation, moving clock, no replay, resume, withdraw and park")
    with guest(db, mode) as d:
        d.control("present clock watch")
        d.control("present simulation lab")
        grant(1, 25, "second")
        grant(2, 25, "second")
        grant(0, 1, "second")
        exhaust(0)
        before = d.sequences[:], d.remaining[:]
        ticks(4)
        assert before==(d.sequences,d.remaining)
        grant(0, 25, "resume")
        ticks(6)
        assert all(t>s for t,s in zip(d.sequences,before[0]))
        print("PASS display stops both surfaces and resumes on a separate grant")
    # Replay the same number of simulation steps without pausing it.
    # A grant that restarted the program would give a different image.
    with guest(db, mode) as d:
        d.control("present clock watch")
        d.control("present simulation lab")
        grant(0, 150, "third")
        grant(1, 1, "third")
        grant(2, 100, "third")
        for _ in range(continued[0]+100):
            ticks(1)
            if d.sequences[2]>=continued[0]:
                break
        assert (d.sequences[2],d.frames[2])==continued
        exhaust(1)
        ticks(3)
        frozen = d.frames[1]
        before = d.sequences[2]
        ticks(5)
        assert frozen==d.frames[1] and d.sequences[2]>before
        grant(1, 30, "resume")
        ticks(5)
        assert frozen!=d.frames[1]
        print("PASS identical simulation after resume and uninterrupted replay, clock can stop alone")
        before = d.sequences[1]
        assert d.control("kill simulation").startswith("retired ")
        assert d.control("inspect simulation") == "retired"
        gone = d.sequences[2]
        assert "lab" not in d.views() and not d.remaining[2]
        assert d.control("kill simulation").startswith("retired ")
        assert d.control("present simulation lab").startswith("retired ")
        grant(2, 20, "revive", "retired")
        # Exercise the worker too, bypassing the console's local retired flag.
        assert d.exchange(2,20,"simulation","again")[0]=="retired"
        ticks(5)
        assert d.sequences[2]==gone and d.sequences[1]>before
        with sqlite3.connect(db) as check:
            held,returned = check.execute("select held_ns,returned from balances join attempts using(sponsor) "
                                          "where sponsor='simulation' order by id desc limit 1").fetchone()
            assert held==0 and returned>0
        print("PASS retired simulation, immediate refund, no resurrection, clock still running")
        old, pid = d.generation[1:], d.pid
        assert d.control("restart simulation watch") == "occupied"
        assert d.control("restart simulation bench").startswith("restarted ")
        assert d.control("restart simulation bench").startswith("active ")
        assert d.state(2) == "unfunded" and d.generation[2] == 1
        assert d.control(f"kill simulation {d.boot} g1").startswith("stale ")
        assert d.control("kill simulation bdeadbeef g2").startswith("stale ")
        for slot in (5, 6):
            assert d.exchange(slot, 2, generations=old)[0] == "stale"
        assert d.exchange(2, 50, "simulation", "late", generations=old)[0] == "stale"
        grant(2, 100, "third", "duplicate")
        grant(2, 50, "reborn")
        credit, clock = d.remaining[2], d.sequences[1]
        # Even a current envelope cannot deliver an earlier execution's query.
        d.exchange(7, 0, query=INSPECT_REQUEST.pack(2, 17, 0))
        assert d.answer == bytes(INSPECT_SIZE) and d.remaining[2] == credit
        assert d.control("inspect simulation frame") == "ok\nframe frames 0 Frames issued to this surface"
        credit = d.remaining[2]
        # Send the old generation with real drawing requests to the guest.
        for n in range(4):
            d.exchange(4, 42+n+3*86400, generations=old)
        assert d.sequences[1] > clock and d.remaining[2] == credit
        assert d.sequences[2] == 0 and d.frames[2] is None
        ticks(2)
        assert d.sequences[2] == 1 and d.frames[2] == first_frame and first_frame
        assert "lab" not in d.views() and "bench" in d.views() and d.pid == pid
        assert d.control("kill simulation").startswith("retired ")
        assert d.control("restart simulation lab").startswith("restarted ")
        assert d.generation[2] == 2 and d.control("kill simulation").startswith("retired ")
        assert d.control("kill clock").startswith("retired ")
        assert d.control("restart clock watch").startswith("restarted ")
        grant(1, 20, "reborn")
        ticks(3)
        assert d.generation[1] == 1 and d.sequences[1] > 0
        print("PASS restart, stale controls and frames rejected, fresh state, same guest", pid, d.cpus, "CPUs")
    with sqlite3.connect(db) as conn:
        rows = conn.execute("select sponsor,funded_ns,held_ns,available_ns,spent_ns from balances").fetchall()
        assert len(rows)==3 and all(held==0 and paid>0 and total==free+paid
                                    for _,total,held,free,paid in rows), rows
        assert conn.execute("select count(*) from attempts").fetchone()==(14,)
        exhausted = conn.execute("select sponsor,charge_ns from attempts where state='exhausted' order by id").fetchall()
        assert exhausted==[("simulation",1000000),("display",1000000),("clock",1000000)], exhausted
        print("PASS fourteen settled grants and no outstanding holds", rows)


if __name__ == "__main__":
    os.chdir(Path(__file__).resolve().parents[1])
    for command in (1, 1<<61, 385<<17|20<<26, 20<<17|18<<26|1<<60):
        try:
            raster([command])
        except ValueError:
            continue
        raise AssertionError("malformed drawing command accepted")
    with tempfile.TemporaryDirectory() as root:
        test(Path(root)/"ledger.sqlite", sys.argv[1] if len(sys.argv)>1 else "hvf")
