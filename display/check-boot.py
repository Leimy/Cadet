"""Exercise guest-directed boot with only the bootstrap and two disks."""
from contextlib import contextmanager
from pathlib import Path
import os
import runpy
import shutil
import sys
import tempfile

from inspect_ledger import totals, snapshot
from live import guest

HERE = Path(__file__).resolve().parents[1]
console = runpy.run_path(str(HERE/"display/check-grants.py"))["console"]


@contextmanager
def bare_board(directory):
    # No shell, loose programs, entry ELFs, compiler or source tree here.
    for name in ("build/storage/store", "build/display/desktop.img"):
        path = directory/name
        path.parent.mkdir(parents=True,exist_ok=True)
        path.symlink_to(HERE/name)
    os.chdir(directory)
    try:
        yield
    finally:
        os.chdir(HERE)


def check(tmp, mode):
    root = tmp/"first"
    root.mkdir()
    script = tmp/"owner.fnl"
    def edit(d, forms):
        script.write_text("(local c cadet)\n"+forms)
        console(root,d,script)

    with guest(root/"sponsors.sqlite",mode) as d:
        edit(d, """
(c.fork :timepiece :zulu)
(c.build :zulu "display/utc.adb")
(c.text :zulu :source (string.gsub (c.text :zulu :source) "91DDFF" "FFB650"))
(c.build :zulu)
(c.surface :sky)
(c.fork-actor :clock :utc)
(c.bind :utc :program :zulu)
(c.bind :utc :surface :sky)
(c.bind :utc :input :unix-time)
(c.put :desktop-boot :extra :utc)
(c.compact :desktop-boot)
(assert (not (pcall c.put :desktop-boot :nic :zulu)))
(assert (not (pcall c.put :boot-display :elf-aarch64 (c.get :zulu :elf-aarch64))))
(c.bind :clock :plan :desktop-boot)
(c.run :clock :plan (fn [s] (assert (not (pcall s.remove :extra)))))
""")
    restored = tmp/"restored"
    restored.mkdir()
    for name in ("spaces.raw","sponsors.raw"):
        shutil.copyfile(root/name,restored/name)
    db = restored/"sponsors.sqlite"
    with bare_board(tmp/"board"):
        with guest(db,mode,automatic=50) as d:
            assert d.names[1:]==["watch","lab","sky"] and d.actors[3]=="utc"
            assert d.startup[3][1:4]==(3,"zulu","sky") and d.startup[3][6]==d.hz//20
            assert totals(d,"time")["held"]==100_000_000
            for _ in range(4):
                d.tick(42,20000*86400)
            mark = 4*(10*384+170)
            assert d.frames[3][mark:mark+4]==bytes.fromhex("50b6ffff")
            print("PASS three funded actors, saved amber UTC, no REPL or loose boot files")
    root = restored
    with guest(db,mode) as d:
        edit(d,'(c.text :zulu :source "unfinished edit")')
    with guest(db,mode,automatic=50) as d:
        assert d.startup[3][0]==10 and 3 in d.retired
        assert totals(d,"time")["held"]==50_000_000
        edit(d,"(c.remove :desktop-boot :extra) (c.compact :desktop-boot)")
    with guest(db,mode,automatic=50) as d:
        assert d.startup[3][0]==1 and 3 in d.retired
        edit(d,"(c.put :desktop-boot :extra :unknown)")
    with guest(db,mode,automatic=50) as d:
        assert d.startup[3][0]==5 and 3 in d.retired and d.remaining[1]
        assert totals(d,"time")["held"]==50_000_000
        print("PASS changed build, compacted removal and missing actor leave the channel free")
    with snapshot(db) as ledger:
        assert ledger.execute("SELECT count(*) FROM network_grants WHERE actor='utc'").fetchone()==(1,)
    # Retain the original valid clock but give the local clock all available time.
    root = tmp/"first"
    db = root/"sponsors.sqlite"
    with guest(db,mode) as d:
        edit(d,"(c.deposit :time 50 :initial)")
    with guest(db,mode,automatic=50) as d:
        assert totals(d,"time")["available"]==0 and not d.remaining[3] and d.state(3)=="unfunded"
        assert d.remaining[1] and d.remaining[2]
        edit(d,'(c.deposit :time 10 :more) (assert (= :funded (. (c.refuel :utc :time 10) :status)))')
        assert d.remaining[3]
        edit(d,'(c.remove :ns_user :ledger)')
    with guest(db,mode,automatic=50) as d:
        assert not any(d.remaining) and d.actors[3]=="utc"
        assert totals(d,"time")["funded"]==60_000_000
        print("PASS no automatic top-up, live refuel and owner ledger revocation")


if __name__=="__main__":
    os.chdir(HERE)
    with tempfile.TemporaryDirectory(dir="/tmp") as folder:
        check(Path(folder),sys.argv[1] if len(sys.argv)>1 else "hvf")
