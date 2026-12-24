"""Two independent saved desktops, real guest boots and a durable Station."""
import argparse
from concurrent.futures import ThreadPoolExecutor
from contextlib import ExitStack
import os
from pathlib import Path
import runpy
import secrets
import subprocess
import sys
import tempfile
import time

from shared import Shared
from station import station
from stationctl import command, manage

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0,str(ROOT/"display"))
from live import guest
console = runpy.run_path(str(ROOT/"display/check-grants.py"))["console"]


def check_store():
    with tempfile.TemporaryDirectory() as tmp:
        path = Path(tmp) / "shared.sqlite"
        db = Shared(path)
        space = db.identity
        put = f"commit {space} 0 0 rate 0-0 a 6"
        assert db.request(put) == "stored 1"
        db.close()  # Forget the reply, then reconnect to the same file.
        db = Shared(path)
        assert db.identity == space and db.request(put) == "already"
        assert db.request("read 0 0") == f"{space} 1;1 rate a 6"
        for i in range(1, 9):
            assert db.request(f"commit {space} {i} 1 k{i} 0-0 op{i} 1") == f"stored {i+1}"
        assert len(db.request("read 0 0").split(";")) == 4
        assert db.request("read 9 8") == f"{space} 9;9 k8 op8 1"
        remove = f"commit {space} 9 1 rate 1-1 b !"
        assert db.request(remove) == "stored 10"
        db.close()
        db = Shared(path)
        try:
            assert db.request("read 9 8") == "retry"
            assert db.request(remove) == "already"
            assert db.request(put) == "retry"
            assert db.request(f"commit {space} 10 1 rate 1-1 c 8") == "deleted"
            assert db.request(f"commit {space} 10 0 rate 0-0 d 8") == "deleted"
            assert db.request(f"commit {space} 10 10 rate 0-0 e 8") == "stored 11"
            assert db.request(f"commit {space} 11 1 rate 1-1 b !") == "changed"
            assert db.request("read 11 10") == f"{space} 11;11 rate e 8"
        finally:
            db.close()
    print("PASS durable values, receipt retries, snapshot pages and deletion markers")


def rpc(desktop, text, lose=False):
    """Submit through guest UDP without the Fennel merge preflight."""
    tag = "CS1 " + secrets.token_hex(16) + " "
    data = (tag + text).encode()
    relay = desktop.peer.relay
    if lose:
        relay.drop_at = relay.rx[0] + 1
    result = desktop.network(14, len(data) | (2 << 16), payload=data)
    if lose:
        assert relay.discarded.wait(5)
        assert desktop.network(15).startswith("blocked 1")
        return
    deadline = time.monotonic()+5
    while not result.startswith("data ") and time.monotonic()<deadline:
        time.sleep(0.005)
        result = desktop.network(15)
    assert result.startswith("data "), result
    response = bytes.fromhex(result[5:]).decode()
    assert response.startswith(tag)
    return response[len(tag):]


def race(desktops, sid, prefix, version):
    # Both requests name the same validated head. Delay neither writer
    # until the other receives a reply. Exactly one append may succeed.
    def proposal(i, head):
        return (f"commit {sid} {head} {version} {prefix}-lost 1-{version} "
                f"{prefix}-writer-{i} {20+i}")

    with ThreadPoolExecutor(max_workers=2) as pool:
        replies = list(pool.map(lambda i: rpc(desktops[i], proposal(i, version)), (0,1)))
    assert sorted(replies)==["retry", f"stored {version+1}"], replies
    loser = replies.index("retry")
    assert rpc(desktops[loser],proposal(loser,version+1))=="changed"
    print("PASS concurrent submissions, single append, stale retry refused")


def check(host,mode):
    before = manage(host,"status")
    assert before["status"]=="running"
    prefix="test-"+secrets.token_hex(5)
    with tempfile.TemporaryDirectory(dir="/tmp") as tmp:
        paths = [Path(tmp)/name for name in ("a","b")]
        for path in paths:
            path.mkdir()

        def run(i,forms):
            script=paths[i]/"session.fnl"
            script.write_text(("(local c cadet)\n"+forms).replace("KEY",prefix))
            console(paths[i],desktops[i],script)

        for online in (True,False,True):
            with ExitStack() as stack:
                desktops=[]
                for path in paths:
                    peer=stack.enter_context(station(host,mode,resident=True)) if online else None
                    desktops.append(stack.enter_context(guest(path/"sponsors.sqlite",mode,4,peer=peer)))
                assert desktops[0].boot!=desktops[1].boot
                print("attached" if online else "offline",*(d.boot for d in desktops))
                if online:
                    for i in (0,1):
                        run(i, """
(assert (not (pcall c.info :shared)))
(local boot (. (c.network) :boot))
(c.deposit :uplink 400 boot)
(each [_ a (ipairs [:nic :ipv4 :udp :application])]
  (assert (= :funded (. (c.refuel a :uplink 100 (.. boot "-" a)) :status))))
""")
                if not online:
                    run(0, """
(c.put :draft :KEY-rate 7)
(c.remove :draft :KEY-note)
(c.put :draft :KEY-new :temporary)
(c.compact :draft)
(assert (not (pcall c.merge :draft [:KEY-rate])))
""")
                    run(1, """
(c.put :draft :KEY-rate 8)
(c.put :draft :KEY-note :late)
(c.put :draft :KEY-new :stale)
(c.put :draft :KEY-extra 42)
(c.compact :draft)
(assert (= 8 (c.get :draft :KEY-rate)))
(assert (not (pcall c.diff :draft)))
""")
                    print("PASS offline same-key edits, removal and compaction without a route")
                elif not (paths[0]/"draft").exists():
                    run(0, """
(c.fork :shared :seed)
(c.put :seed :KEY-rate 6)
(c.put :seed :KEY-note :original)
(c.merge :seed [:KEY-rate :KEY-note])
""")
                    for i in (0,1):
                        run(i, """
(assert (. (c.network) :peer :resident))
(c.fork :shared :draft)
(assert (= 6 (c.get :draft :KEY-rate)))
(assert (= :original (c.get :draft :KEY-note)))
""")
                    sid, cut = rpc(desktops[1],"read 0 0").split(";")[0].split()
                    lost = f"commit {sid} {cut} {cut} {prefix}-lost 0-0 {prefix}-once 19"
                    rpc(desktops[1], lost, lose=True)
                else:
                    assert rpc(desktops[0],lost)=="already"
                    print("PASS discarded UDP acknowledgement, retry from a new guest")
                    race(desktops, sid, prefix, int(cut)+1)
                    run(0, """
(c.merge :draft [:KEY-rate :KEY-note :KEY-new])
(assert (= :already (. (c.merge :draft [:KEY-rate]) :KEY-rate)))
(c.fork :shared :erase)
(c.remove :erase :KEY-new)
(c.merge :erase [:KEY-new])
""")
                    head = rpc(desktops[1],"read 0 0").split(";")[0].split()[1]
                    # The app must refuse outdated writes even if the client's
                    # preview is skipped and the request names the latest head.
                    for key, expected in (("new","deleted"),("rate","changed")):
                        version = "0-0" if key=="new" else "1-1"
                        req = f"commit {sid} {head} {cut} {prefix}-{key} {version} {prefix}-stale 8"
                        assert rpc(desktops[1],req)==expected
                    print("PASS guest rejected stale change and absent-create-delete directly")
                    run(1, """
(local diff (c.diff :draft))
(assert (= :changed diff.KEY-rate.status))
(assert (= :deleted diff.KEY-note.status diff.KEY-new.status))
(local r (c.merge :draft [:KEY-rate :KEY-note :KEY-new :KEY-extra]))
(assert (= :changed r.KEY-rate))
(assert (= :deleted r.KEY-note r.KEY-new))
(assert (= 42 (c.get :shared :KEY-extra)))
(assert (= 7 (c.get :shared :KEY-rate)))
(assert (= nil (c.get :shared :KEY-note) (c.get :shared :KEY-new)))
(assert (= :late (c.get :draft :KEY-note)))
(print "PASS competing edits, delete/edit, absent-create-delete and disjoint publication")
(c.fork :shared :resolution)
(c.put :resolution :KEY-note :intentional)
(c.merge :resolution [:KEY-note])
(assert (= :changed (. (c.merge :draft [:KEY-note]) :KEY-note)))
(assert (= :intentional (c.get :shared :KEY-note)))
""")
                    run(0, """
(assert (= :changed (. (c.merge :draft [:KEY-note]) :KEY-note)))
(c.fork :shared :cleanup)
(each [_ key (ipairs [:KEY-rate :KEY-note :KEY-extra :KEY-lost])] (c.remove :cleanup key))
(c.merge :cleanup [:KEY-rate :KEY-note :KEY-extra :KEY-lost])
(assert (= nil (c.get :shared :KEY-lost) (c.get :shared :KEY-note) (c.get :shared :KEY-rate) (c.get :shared :KEY-extra)))
(print "PASS fresh deliberate recreation, refused late delete, test keys removed")
""")
                if online:
                    for d in desktops:
                        count=d.peer.relay.tx[0]
                        assert count>0
                        d.peer.verify(count)
        after=manage(host,"status")
        assert before["boot"]==after["boot"] and before["space"]==after["space"]
        print("PASS same Station",after["space"],"cursor",after["cursor"])


if __name__=="__main__":
    os.chdir(ROOT)
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("host",nargs="?")
    parser.add_argument("--accel",default="hvf",choices=["hvf","tcg"])
    args=parser.parse_args()
    check_store()
    if args.host:
        check(args.host,args.accel)
    else:
        with tempfile.TemporaryDirectory(dir="/tmp") as tmp:
            home=Path(tmp)
            with subprocess.Popen(command(home,"serve")+["--accel",args.accel],stdout=subprocess.PIPE) as proc:
                assert proc.stdout.readline()
                try:
                    check(home,args.accel)
                finally:
                    assert manage(home,"stop")["status"]=="stopped"
                    assert proc.wait(timeout=10)==0
