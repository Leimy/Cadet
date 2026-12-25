"""Exercise affine grants through the REPL, two real guests and a reopened ledger."""
from concurrent.futures import ThreadPoolExecutor
import os
from pathlib import Path
import socket
from hashlib import sha256
from inspect_ledger import snapshot, totals
import sqlite3
import subprocess
import sys
import tempfile
import threading

from live import guest
sys.path.insert(0, str(Path(__file__).resolve().parents[1]/"net"))
from station import station


def console(folder, d, script, barrier=None):
    # Same owner protocol as the Drawterm window. Keep the display still
    # during the Fennel assertions, then drive the funded guest below.
    endpoint = str(folder/"control")
    with socket.socket(socket.AF_UNIX) as listener:
        listener.bind(endpoint)
        listener.listen()
        listener.settimeout(0.1)
        with subprocess.Popen(["build/spaces/cadet", folder, script],
                              env=dict(os.environ, CADET_LIVE=endpoint, CADET_IMAGES=str(d.images),
                                       **({"CADET_SHARED":"1"} if d.peer and d.peer.resident else {}))) as shell:
            while shell.poll() is None:
                try:
                    link, _ = listener.accept()
                except socket.timeout:
                    continue
                with link, link.makefile("rb") as stream:
                    if barrier and stream.peek(4).startswith(b"udp "):
                        barrier.wait(timeout=10)
                    d.respond(link, stream)
            assert shell.returncode == 0
    Path(endpoint).unlink()


def send(d, request, status):
    header = d.control(request).splitlines()[0].split()
    assert header[0] == status, (request.split()[0], status, header[0])
    return header


def balance(d):
    a=totals(d,"physics")
    assert a["funded"]==15_000_000==a["held"]+a["spent"]+a["forfeited"]+a["available"]
    return a["held"],a["spent"],a["forfeited"],a["available"]


def test(folder, mode):
    db = folder/"sponsors.sqlite"
    with guest(db, mode) as d:
        console(folder, d, "display/grants.fnl")
        print("PASS Fennel console on", d.cpus, "CPUs")
        for _ in range(10000):
            if not d.remaining[2] and not d.blocked:
                break
            d.tick(42)
        assert d.sequences[2] and not d.remaining[2]
        assert balance(d)[0] == 0
        send(d, "grant simulation physics 1 second e2", "duplicate")
        assert not d.remaining[2]
        original = "grant simulation physics 1 second e2"
        before = balance(d)
        send(d, "compact physics e2", "compacted")
        assert balance(d) == before
    with snapshot(db) as c:
        assert c.execute("select count(*) from display_caps").fetchone()==(0,)
        assert c.execute("select space,length(chunk) from programs where sponsor='physics'").fetchall()==[
            (":display:physics:$spent",0)]
        high,=c.execute("select max(id) from attempts").fetchone()
        print("PASS simulation exhausted, pinned images removed, accounting preserved", before)

    with guest(db, mode) as d:
        assert send(d, "epoch physics", "ok")[-2] == "3"
        for stale in (original, "grant simulation physics 1 second", "compact physics e2"):
            send(d, stale, "stale")
        assert not d.remaining[2] and balance(d)==before
        fresh=send(d,"grant simulation physics 1 second e3","funded")
        assert int(fresh[1])>high
        after=balance(d),d.remaining[:]
        send(d,original,"stale")
        send(d,"grant simulation physics 1 second e3","duplicate")
        assert (balance(d),d.remaining)==after
        print("PASS delayed identical request rejected before and after reuse across boot")
        try:
            with guest(db,mode):
                raise AssertionError("second writer to one raw volume")
        except BlockingIOError:
            pass
        ticket=send(d,"reserve physics 2 race e3","reserved")[-1]
        assert ticket==send(d,"reserve physics 2 race e3","duplicate")[-1]
        send(d,f"give clock physics 1 {ticket} e3","conflict")
        send(d,f"give clock desktop 2 {ticket} e3","stale")
        send(d,"give clock physics 2 tdeadbeef e3","stale")
        # Two callers share the same serialized issuer, as in Drawterm.
        barrier=threading.Barrier(2)
        lock=threading.Lock()
        def give(_):
            barrier.wait(timeout=5)
            with lock:
                return d.control(f"give clock physics 2 {ticket} e3").split()[0]
        with ThreadPoolExecutor(2) as pool:
            assert sorted(pool.map(give,range(2)))==["duplicate","funded"]
        assert d.remaining[1] and balance(d)[0]==3_000_000
        send(d,"compact physics e3","busy")
        print("PASS single volume owner and one funded clock")
        held=send(d,"reserve physics 1 carry e3","reserved")
    with guest(db, mode) as d:
        assert balance(d)[0]==1_000_000
        send(d, "compact physics e3", "busy")
        retry = send(d, "reserve physics 1 carry e3", "duplicate")
        assert (held[1],held[-1]) == (retry[1],retry[-1])
        send(d, f"surrender physics 1 {retry[-1]} e3", "returned")
        before = balance(d)
        assert before[0] == 0 and before[2] == 0
        send(d, "compact physics e3", "compacted")
        assert balance(d) == before
        replacement = send(d, "reserve physics 1 carry e4", "reserved")
        assert replacement[-1] != held[-1]
        for epoch in ("e3", "e4"):
            send(d, f"give clock physics 1 {held[-1]} {epoch}", "stale")
            send(d, f"surrender physics 1 {held[-1]} {epoch}", "stale")
        assert not d.remaining[1] and balance(d)[0] == 1_000_000
        send(d, f"surrender physics 1 {replacement[-1]} e4", "returned")
        send(d, "compact physics e4", "compacted")
        assert balance(d) == before
        print("PASS reopened hold, refunds preserved and retired ticket cannot spend a new grant")
    # Seed a legacy ledger at the boundary and exercise the importer.
    limit=folder/"limit.sqlite"
    subprocess.run(["build/storage/store","fund",limit,"physics","1","start"],check=True)
    with sqlite3.connect(limit) as c:
        c.execute("insert into display_epochs values('physics',?)",(2**63-1,))
    with guest(limit,mode) as d:
        send(d, f"compact physics e{2**63-1}", "full")
        assert int(send(d, "epoch physics", "ok")[-2]) == 2**63-1
        send(d, original, "stale")
        print("PASS epoch limit refuses wraparound")


def live_load(folder, mode):
    db = folder/"sponsors.sqlite"
    with guest(db, mode) as d:
        pid = d.pid
        console(folder, d, "display/load.fnl")
        utc = (d.images/"actor.elf").read_bytes()
        assert utc not in [Path(f"build/display/live/{name}.elf").read_bytes() for name in ("clock","simulation")]
        for epoch, local in [(20000*86400-1, 57599), (20000*86400, 57600)]:
            previous = d.sequences[1:]
            for _ in range(4):
                d.tick(local, epoch)
            assert d.sequences[1]==previous[0]+1 and d.sequences[3]==previous[2]+1
            assert d.sequences[2]>previous[1] and set(d.views())=={'watch','lab','sky'}
            rows = d.space("outputs").splitlines()
            assert f" time s {local} " in next(r for r in reversed(rows) if r.startswith("clock "))
            assert f" utc s {epoch%86400} " in next(r for r in reversed(rows) if r.startswith("utc "))
            assert d.pid == pid and len(set(d.frames[1:])) == 3 and all(d.frames[1:])
        print("PASS three moving surfaces, UTC midnight, independent local time and both ELF fingerprints", pid, d.cpus, "CPUs")
        # A missing binding must never turn into an invented midnight.
        for source in ("local-time","none"):
            send(d,"kill utc","retired")
            if source=="none":
                script = folder/"without-input.fnl"
                script.write_text("(cadet.bind :utc :program :timepiece) (cadet.remove :ns_utc :input)")
                console(folder,d,script)
            # The shell has exited. Only the actor name goes to the controller.
            assert d.control("start utc").startswith("restarted ")
            send(d,"grant utc time 10 missing-"+source,"funded")
            for _ in range(3):
                d.tick(0,20000*86400)
            assert d.state(3)=="retired" and d.frames[3] is None and d.sequences[3]==0
            assert d.state(1)=="active" and " time s 0 " in d.space("outputs")
        print("PASS absent clock sources retire without a result, actual local midnight is valid")
    with snapshot(db) as ledger:
        assert ledger.execute("select chunk from network_grants join attempts on attempt=id "
            "join programs using(space) where actor='utc' order by id limit 2").fetchall()==[(sha256(utc).digest(),)]*2
        assert ledger.execute("select held_ns from balances where sponsor='time'").fetchone()==(0,)


def image_sizes(folder, mode):
    # Cross both the SHA-256 padding boundary and a private-page boundary.
    # The extra bytes lie beyond the ELF segments but are part of its identity.
    db = folder/"sponsors.sqlite"
    expected = []
    with guest(db, mode) as d:
        clock = Path("build/display/live/clock.elf").read_bytes()
        boundary = ((len(clock)+8+3967)//3968)*3968
        forms = ["(local c cadet)", "(c.new :sizes)", "(c.surface :sky)",
                 "(c.bind :probe :program :sizes)", "(c.bind :probe :surface :sky)",
                 "(c.bind :probe :input :local-time)", "(c.deposit :test 150 :initial)",
                 "(assert (= :funded (. (c.refuel :display :test 100 :display) :status)))"]
        for i, size in enumerate((boundary-9, boundary-8, boundary, 65536)):
            data = clock.ljust(size, b"x")
            path = folder/f"size{i}.elf"
            path.write_bytes(data)
            expected.append((sha256(data).digest(),))
            forms.extend([f'(c.executable :sizes :aarch64 "{path}")',
                          '(assert (= :started (. (c.start :probe) :status)))',
                          f'(assert (= :funded (. (c.refuel :probe :test 10 :run{i}) :status)))',
                          '(assert (= :retired (c.kill :probe)))'])
        script = folder/"sizes.fnl"
        script.write_text("\n".join(forms))
        console(folder, d, script)
    with snapshot(db) as ledger:
        rows = ledger.execute("select chunk from network_grants join attempts on attempt=id "
                              "join programs using(space) where actor='probe' order by id").fetchall()
        assert rows == expected
    print("PASS guest ELF fingerprints across padding, exact fragments and 64 KiB")


def network(folder, mode):
    db = folder/"sponsors.sqlite"
    with guest(db,mode) as d:
        console(folder,d,"display/network.fnl")
        assert d.control("present simulation lab").startswith("ok ")
        for _ in range(5):
            d.tick(42)
        assert d.sequences[2] > 1
    with snapshot(db) as ledger:
        rows = ledger.execute("SELECT DISTINCT boot, actor FROM network_grants").fetchall()
        assert set(rows) == {(d.boot_id, name) for name in
                             ("nic","ipv4","udp","application","display","clock","simulation")}
        for funded, held, spent, free, lost in ledger.execute(
                "SELECT funded_ns,held_ns,spent_ns,available_ns,forfeited_ns FROM balances"):
            assert held == lost == 0 and 0 < spent <= funded and spent+free == funded
        print("PASS display and network grants settled against one SQLite boot",d.boot_id)


def lan(folder, mode):
    with station(None, mode, 4) as peer:
        peer.relay.drop_at = 3
        with guest(folder/"sponsors.sqlite",mode,peer=peer) as d:
            console(folder,d,"display/lan.fnl")
            assert peer.relay.discarded.wait(1)
            assert d.control("present simulation lab").startswith("ok ")
            for _ in range(5):
                d.tick(42)
            assert d.sequences[2] > 1
            peer.verify(3)  # three on the wire, two delivered to the client
            print("PASS drawing advances with the third reply lost")


if __name__ == "__main__":
    os.chdir(Path(__file__).resolve().parents[1])
    with tempfile.TemporaryDirectory(dir="/tmp") as root:
        lan(Path(root), sys.argv[1] if len(sys.argv)>1 else "hvf")
    with tempfile.TemporaryDirectory(dir="/tmp") as root:
        network(Path(root), sys.argv[1] if len(sys.argv)>1 else "hvf")
    with tempfile.TemporaryDirectory(dir="/tmp") as root:
        live_load(Path(root), sys.argv[1] if len(sys.argv)>1 else "hvf")
    with tempfile.TemporaryDirectory(dir="/tmp") as root:
        image_sizes(Path(root), sys.argv[1] if len(sys.argv)>1 else "hvf")
    with tempfile.TemporaryDirectory(dir="/tmp") as root:
        folder = Path(root)
        with guest(folder/"sponsors.sqlite", sys.argv[1] if len(sys.argv)>1 else "hvf",
                   program="display/sketch.adb") as d:
            console(folder, d, "display/discovery.fnl")
            digest=sha256(Path("build/display/live/clock.elf").read_bytes()).digest()
            for _ in range(4):
                d.tick(42)
            assert d.frames[2][:4] == bytes.fromhex("492523ff")
            assert d.control("inspect simulation gravity") == "ok\ngravity px/tick2 1 Downward acceleration per step"
            print("PASS separately linked sketch, guest service and first sky pixel")
        with snapshot(folder/"sponsors.sqlite") as ledger:
            assert ledger.execute("select actor,source,chunk from network_grants join attempts on attempt=id "
                "join programs using(space) where ref='twin'").fetchall()==[("clock-2",b"clock-2",digest)]
    with tempfile.TemporaryDirectory(dir="/tmp") as root:
        test(Path(root), sys.argv[1] if len(sys.argv)>1 else "hvf")
