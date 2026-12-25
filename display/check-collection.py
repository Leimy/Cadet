"""Recover a legacy fork, race a checkpoint and crash during an object upload."""
import os
from pathlib import Path
import runpy
import signal
import struct
import subprocess
import sys
import tempfile

from live import guest
from volume import volume

console = runpy.run_path("display/check-grants.py")["console"]


def rpc(d, op, name, data=b"", seen=0, offset=0, total=None, status=0):
    packet = struct.pack("<4Q48s", op, seen, offset, len(data) if total is None else total,
                         name.encode()) + data
    reply = d.collection(packet)
    code, revision, size = struct.unpack_from("<3Q", reply)
    assert code == status and size == len(reply)-24, (name,op,code)
    return revision, bytes(reply[24:])


def check(root, mode, cpus):
    path = root/"sponsors.sqlite"
    script = root/"check.fnl"
    script.write_text("""
(local c cadet)
(c.put :main :rate 2)
(c.fork :main :draft)
(c.bind :writer :work :draft)
""")
    subprocess.run(["build/spaces/cadet",root,script],check=True)
    old = {p:p.read_bytes() for p in root.glob("*/*") if p.is_file()}
    assert root/"draft"/"origin" in old
    script.write_text("""
(local c cadet)
(assert (= :guest (. (c.where :draft) :source) (. (c.where :ns_writer) :source)))
(assert (= :draft (. (c.bindings :writer) :work)))
(c.put :draft :rate 3)
(c.compact :draft)
(c.bind :writer :work :main)
(c.text :draft :source (string.rep "S" 8192))
""")
    killed = False
    try:
        with guest(path,mode,cpus) as d:
            before = d.book(14)
            oldrev,journal = rpc(d,2,"draft")
            console(root,d,script)
            rev,committed = rpc(d,2,"draft")
            assert rev>oldrev and committed!=journal
            rpc(d,6,"draft",journal,oldrev,status=2)
            assert rpc(d,2,"draft") == (rev,committed)
            assert rpc(d,3,"draft")[1] == old[root/"draft"/"origin"]
            # A console cannot invoke the private issuer's launch operations.
            for op in (8,9,10,11):
                assert rpc(d,op,"writer",status=3)==(0,b"")
            rpc(d,7,".elf-ABC123",b"original")
            rpc(d,7,".elf-ABC123",b"other",status=2)
            rpc(d,5,".elf-ABC123",b"changed",1,status=2)
            assert before==d.book(14), "Space traffic spent bookkeeper credit"
            assert rpc(d,7,".txt-ABC123",b"a"*3968,total=4000)==(0,b"")
            rpc(d,2,".txt-ABC123",status=1)
            print("PASS independent disk and credit, stale checkpoint and object overwrite refused",d.cpus)
            assert d.pid>1
            os.kill(d.pid,signal.SIGKILL)
            killed=True
    except RuntimeError as e:
        if not killed or "display shutdown failed" not in str(e):
            raise
    assert all(p.read_bytes()==data for p,data in old.items())
    script.write_text("""
(local c cadet)
(assert (= :main (. (c.bindings :writer) :work) (. (c.info :draft) :parent)))
(assert (= 2 (c.get :main :rate)))
(assert (= 3 (c.get :draft :rate)))
(assert (= (string.rep "S" 8192) (c.text :draft :source)))
(c.merge :draft [:rate])
(assert (= 3 (c.get :main :rate)))
""")
    with guest(path,mode,cpus) as d:
        assert rpc(d,2,"draft")== (rev,committed)
        assert rpc(d,2,".elf-ABC123")== (1,b"original")
        rpc(d,7,".txt-ABC123",b"b"*32,offset=3968,total=4000,status=3)
        rpc(d,2,".txt-ABC123",status=1)
        console(root,d,script)
        print("PASS interrupted upload absent, committed text, namespace and fork recovered and merged")
    (root/"spaces.raw").rename(root/"backup.raw")
    try:
        with volume(path,collection=True):
            raise AssertionError("reimported the stale namespace")
    except RuntimeError as e:
        assert "missing desktop Space volume" in str(e)
    print("PASS no fallback to old journals")


if __name__=="__main__":
    with tempfile.TemporaryDirectory(dir="/tmp") as tmp:
        check(Path(tmp),sys.argv[1] if len(sys.argv)>1 else "hvf",
              int(sys.argv[2]) if len(sys.argv)>2 else 4)
