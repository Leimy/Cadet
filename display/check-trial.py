"""Cold boot a fork, reject bad plans before grants and crash a valid trial."""
import os
from pathlib import Path
import runpy
import signal
import sys
import tempfile

from live import guest
from inspect_ledger import totals

console = runpy.run_path(str(Path(__file__).with_name("check-grants.py")))["console"]


def check(root, mode):
    def edit(d, forms):
        script = root/"trial.fnl"
        script.write_text("(local c cadet)\n"+forms)
        console(root, d, script)

    def boot():
        return guest(root/"sponsors.sqlite", mode, automatic=50)

    with boot() as d:
        edit(d, """
(c.fork :desktop-boot :quiet)
(c.remove :quiet :simulation)
(c.compact :quiet)
(assert (not (pcall c.boot :main)))
(c.run :clock :program (fn [s] (assert (not (pcall c.boot :quiet)))))
(assert (= :quiet (. (c.boot :quiet) :pending)))
(assert (not (. (c.boot :desktop-boot) :pending)))
(c.boot :quiet)
""")
    killed = False
    try:
        with boot() as d:
            assert d.remaining[1] and 2 in d.retired
            assert totals(d,"physics")["held"] == 0
            edit(d, """
(assert (= :quiet (. (c.boot) :active)))
(assert (not (. (c.boot) :pending)))
(assert (= :simulation (c.get :desktop-boot :simulation)))
""")
            for _ in range(4):
                d.tick(42,20000*86400)
            assert d.frames[1] and not d.frames[2]
            assert d.pid>1
            os.kill(d.pid,signal.SIGKILL)
            killed = True
    except RuntimeError as exc:
        if not killed or "display shutdown failed" not in str(exc):
            raise
    assert killed
    with boot() as d:
        assert d.remaining[1] and d.remaining[2]
        edit(d, """
(assert (= :desktop-boot (. (c.boot) :active)))
(c.put :quiet :extra :missing)
(c.boot :quiet)
""")
        print("PASS clock-only fork ran once, crash restored simulation")
    with boot() as d:
        assert d.remaining[1] and d.remaining[2] and 3 in d.retired
        assert totals(d,"time")["held"]==50_000_000
        edit(d, """
(assert (= :quiet (. (c.boot) :rejected)))
(assert (= 5 (. (c.boot) :reason)))
(c.remove :quiet :extra)
(c.boot :quiet)
(c.compact :quiet)
""")
    with boot() as d:
        assert d.remaining[2]
        edit(d, """
(assert (= 2 (. (c.boot) :reason)))
(c.put :quiet :nic :boot-display)
(c.boot :quiet)
""")
    with boot() as d:
        assert d.remaining[2]
        edit(d, """
(assert (= 12 (. (c.boot) :reason)))
(assert (= :desktop-boot (. (c.boot) :active)))
(assert (not (. (c.boot) :pending)))
""")
        edit(d, """
(c.merge :quiet [:simulation])
(assert (not (c.get :desktop-boot :simulation)))
(assert (= :boot-nic (c.get :desktop-boot :nic)))
""")
    with boot() as d:
        assert 2 in d.retired and d.remaining[1]
        edit(d,"(assert (= :desktop-boot (. (c.boot) :active)))")
    print("PASS missing actor, changed revision and device swap restored parent before grants")
    print("PASS selective merge kept only the requested change on the next boot")


if __name__=="__main__":
    os.chdir(Path(__file__).resolve().parents[1])
    with tempfile.TemporaryDirectory(dir="/tmp") as tmp:
        check(Path(tmp),sys.argv[1] if len(sys.argv)>1 else "hvf")
