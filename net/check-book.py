"""Disposable Station only. Starve the network, refuel, kill QEMU, then reboot twice."""
import argparse
from contextlib import contextmanager
import json
import os
import runpy
from pathlib import Path
import signal
import subprocess
import sys
import tempfile
import time

from station import station
from stationctl import command, manage

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0,str(ROOT/"display"))
from live import guest
console = runpy.run_path(str(ROOT/"display/check-grants.py"))["console"]


@contextmanager
def launch(home, mode, starve=False):
    env = os.environ.copy()
    if starve:
        env["CADET_TEST_STARVE"] = "1"
    with subprocess.Popen(command(home,"serve")+["--accel",mode],stdout=subprocess.PIPE,env=env) as proc:
        try:
            first = json.loads(proc.stdout.readline())
            assert first["ledger"]["source"]=="guest"
            yield first, proc
        finally:
            if proc.poll() is None:
                try:
                    assert manage(home,"stop")["status"]=="stopped"
                    assert proc.wait(timeout=10)==0
                finally:
                    if proc.poll() is None:
                        proc.terminate()


def check(home, mode):
    with launch(home,mode,True) as (cold, proc):
        assert all(v==0 for v in cold["remaining_ms"].values()),cold
        reserve = cold["bookkeeper"]
        assert reserve["remaining_ticks"]>0 and reserve["recovery_grants"]==1
        # Bring up the actual VirtIO receive ring before offering a frame.
        interface=manage(home,"refuel-interface")
        assert interface["remaining_ms"]["application"]==0
        assert interface["bookkeeper"]["remaining_ticks"]<reserve["remaining_ticks"]
        assert all(interface["remaining_ms"][k]>0 for k in ("nic","ipv4","udp"))
        assert interface["ledger"]["accounts"]["application"]==cold["ledger"]["accounts"]["application"]
        path=home/"client"
        path.mkdir()
        with station(home,mode,resident=True) as peer, guest(path/"sponsors.sqlite",mode,4,peer=peer) as client:
            script=path/"fund.fnl"
            script.write_text("""
(local c cadet)
(c.deposit :client 400 :start)
(each [_ actor (ipairs [:nic :ipv4 :udp :application])]
  (assert (= :funded (. (c.refuel actor :client 100 actor) :status))))
""")
            console(path,client,script)
            data=b"one waiting packet"
            assert client.network(14,len(data)|(1<<16),payload=data)=="submitted 1"
            deadline=time.monotonic()+5
            while True:
                parked=manage(home,"status")
                if parked["pending"]==parked["received"]==1:
                    break
                assert time.monotonic()<deadline
            assert parked["bookkeeper"]==interface["bookkeeper"] and parked["frames"]==0
            assert client.network(15).startswith("blocked")
            live=manage(home,"refuel-service")
            assert live["boot"]==cold["boot"] and live["sqlite"]=="3.55.0"
            assert live["bookkeeper"]["remaining_ticks"]<parked["bookkeeper"]["remaining_ticks"]
            for slot,row in live["ledger"]["accounts"].items():
                assert row["attempt"]==2 and row["held"]==250_000_000
                assert row["spent"]==cold["ledger"]["accounts"][slot]["held"]
            deadline=time.monotonic()+5
            while True:
                answer=client.network(15)
                if answer.startswith("data "):
                    break
                assert time.monotonic()<deadline
                time.sleep(.01)
            assert bytes.fromhex(answer[5:])==data.upper()
            peer.verify(1)
        retry=manage(home,"refuel")
        assert retry["ledger"]==live["ledger"] and retry["bookkeeper"]==live["bookkeeper"]
        assert retry["frames"]==1 and not retry["pending"]
        assert not list(home.glob("boot-*/sponsors.sqlite*"))
        assert (home/"sponsors.raw").stat().st_size==1024*1024
        print("PASS all four empty, reserved CPU resumed one packet, duplicate refuel and idle cost zero")
        # This PID belongs exclusively to this temporary owner, never a remote station.
        os.kill(cold["pid"],signal.SIGKILL)
        assert proc.wait(timeout=10)!=0
    with launch(home,mode) as (reboot, _):
        assert reboot["space"]==live["space"] and reboot["boot"]!=live["boot"]
        for slot,row in reboot["ledger"]["accounts"].items():
            before=live["ledger"]["accounts"][slot]
            assert row["attempt"]==3 and row["forfeited"]==before["held"]
            assert row["spent"]==before["spent"] and row["funded"]==before["funded"]+row["held"]
        print("PASS lost retirement receipts forfeited once, both volumes reopened")
    with launch(home,mode) as (clean, _):
        for slot,row in clean["ledger"]["accounts"].items():
            prev=reboot["ledger"]["accounts"][slot]
            used=row["spent"]-prev["spent"]
            assert row["attempt"]==4 and row["forfeited"]==prev["forfeited"]
            assert 0<used<prev["held"] and row["funded"]==prev["funded"]+used
        print("PASS normal shutdown returned unused credit, next boot funded only the shortfall")


if __name__=="__main__":
    os.chdir(ROOT)
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--accel",choices=["hvf","tcg"],default="hvf")
    args=parser.parse_args()
    with tempfile.TemporaryDirectory(dir="/tmp") as tmp:
        check(Path(tmp),args.accel)
