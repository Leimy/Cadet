"""Exercise two simultaneous Keel desktops, detach both and boot another."""
import argparse
from concurrent.futures import ThreadPoolExecutor
from contextlib import ExitStack
import os
from pathlib import Path
import runpy
import subprocess
import sys
import tempfile
import threading
import time

from station import attachment, station
from stationctl import command, manage

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0,str(ROOT/"display"))
from live import guest
console = runpy.run_path(str(ROOT/"display/check-grants.py"))["console"]


def check(host, mode):
    initial = manage(host,"status")
    assert initial["status"]=="running"
    boot = initial["boot"]
    with tempfile.TemporaryDirectory(dir="/tmp") as tmp:
        def round_trip(ids):
            with ExitStack() as stack:
                clients = []
                for name in ids:
                    path = Path(tmp)/name
                    path.mkdir()
                    peer = stack.enter_context(station(host,mode,resident=True))
                    display = stack.enter_context(guest(path/"sponsors.sqlite",mode,4,peer=peer))
                    assert peer.boot == boot and peer.pid == initial["pid"]
                    clients.append((path,peer,display))
                status = manage(host,"status")
                assert status["clients"]>=len(ids) and status["boot"]==boot
                assert len({d.boot for _,_,d in clients})==len(ids)
                gate = threading.Barrier(len(ids))
                with ThreadPoolExecutor(max_workers=len(ids)) as pool:
                    jobs = [pool.submit(console,path,d,"net/clients.fnl",gate) for path,_,d in clients]
                    try:
                        for job in jobs:
                            job.result()
                    except Exception:
                        for _,peer,_ in clients:
                            print("client tx/rx",peer.relay.tx,peer.relay.rx,
                                  "receiver",peer.remote("sample"))
                        raise
                for _,peer,_ in clients:
                    peer.verify(12)
        round_trip(("alpha","beta"))
        # Simulate a client that exits without sending the detach command.
        # Closing the control pipe must suffice to reclaim the route.
        with attachment(host) as (_,_,remote):
            assert remote("ready")["result"].split("\t")[1] == str(int(boot[1:],16))
        idle = manage(host,"status")
        time.sleep(1)
        later = manage(host,"status")
        if initial["clients"] == 0 and idle["frames"]==later["frames"]:
            assert later["clients"]==0 and idle["remaining_ms"]==later["remaining_ms"]
            assert idle["bookkeeper"]==later["bookkeeper"] and idle["ledger"]==later["ledger"]
            print("PASS no clients and unchanged actor grants",boot)
        round_trip(("return",))
    final = manage(host,"status")
    assert final["boot"]==boot and final["pid"]==initial["pid"]
    assert final["frames"]>=initial["frames"]+36 and final["peak_clients"]>=2
    print("PASS simultaneous sessions and reconnect",final)


if __name__ == "__main__":
    os.chdir(ROOT)
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("host",nargs="?")
    parser.add_argument("--accel",choices=["hvf","tcg"],default="hvf")
    args = parser.parse_args()
    if args.host:
        check(args.host,args.accel)
    else:
        with tempfile.TemporaryDirectory(dir="/tmp") as directory:
            home = Path(directory)
            with subprocess.Popen(command(home,"serve")+["--accel",args.accel],stdout=subprocess.PIPE) as proc:
                assert proc.stdout.readline()
                try:
                    check(home,args.accel)
                finally:
                    assert manage(home,"stop")["status"]=="stopped"
                    assert proc.wait(timeout=10)==0
