#!/usr/bin/env python3
"""Manage one Cadet receiver in the SSH owner's home directory."""
import argparse
import json
import os
from pathlib import Path
import shlex
import subprocess
import sys

from pair import read_line, require, stop

# The service owns its terminal, log and guest independently of this SSH
# request. No daemon outside the user account or login item is installed.
START = """
import fcntl, json, os, pathlib, subprocess, sys, time
os.umask(0o077)
root = pathlib.Path.home()/".cadet-station"
root.mkdir(mode=0o700,exist_ok=True)
if root.is_symlink() or root.stat().st_uid != os.getuid() or root.stat().st_mode & 0o077:
    sys.exit("expected a private ~/.cadet-station directory")
runtime = root/"runtime"
runtime.mkdir(mode=0o700,exist_ok=True)
data = sys.stdin.buffer.read(int(sys.stdin.buffer.readline()))
with (root/"launch.lock").open("a") as startup:
    fcntl.flock(startup,fcntl.LOCK_EX)
    job = [sys.executable,"-Bu","net/resident.py"]
    with (root/"running.lock").open("a") as lock:
        try:
            fcntl.flock(lock,fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            subprocess.run(job+["status"],cwd=runtime,check=True)
            sys.exit(0)
        subprocess.run(["tar","-xzf","-"],cwd=runtime,input=data,check=True)
    with (root/"station.log").open("ab") as log:
        proc = subprocess.Popen(job+["serve","--cpus",sys.argv[1],"--accel",sys.argv[2]],
                                cwd=runtime,start_new_session=True,stdin=subprocess.DEVNULL,
                                stdout=log,stderr=log,close_fds=True)
    for _ in range(150):
        if proc.poll() is not None:
            break
        if (root/"control").is_socket():
            state = subprocess.check_output(job+["status"],cwd=runtime)
            if json.loads(state)["status"]=="running":
                sys.stdout.buffer.write(state)
                sys.exit(0)
        time.sleep(0.1)
    sys.exit("Station did not report ready. Check ~/.cadet-station/station.log on the receiver.")
"""


def command(host, action):
    if isinstance(host, Path):  # isolated local test
        return [sys.executable, "-Bu", str(Path(__file__).with_name("resident.py")),
                action, "--root", str(host)]
    return ["ssh","-4","-T","-o","BatchMode=yes","-o","ConnectTimeout=8","--",host,
            'python3 -Bu "$HOME/.cadet-station/runtime/net/resident.py" ' + shlex.quote(action)]


def manage(host, action):
    return json.loads(subprocess.check_output(command(host,action),timeout=35))


def start(host, cpus, accel, portable):
    from pair_bundle import package, upload
    bundle = package(portable, initial=True, station=True, resident=True)
    argv = ["python3","-Bu","-c",START,str(cpus),accel]
    process = upload(host, shlex.join(argv), bundle)
    try:
        report = json.loads(read_line(process))
    finally:
        stop(process)
    require(process.returncode==0 and report["status"]=="running","Station did not start")
    return report


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="action",required=True)
    for action in ("start","status","refuel","stop"):
        p = commands.add_parser(action)
        p.add_argument("host")
        if action=="refuel":
            p.add_argument("--sponsor",choices=["interface","service"],help="only refill this sponsor's exhausted actors")
        if action=="start":
            p.add_argument("--portable",action="store_true",help="include Homebrew QEMU and libraries")
            p.add_argument("--cpus",type=int,default=os.getenv("CADET_PEER_CPUS","4"))
            p.add_argument("--accel",choices=["hvf","tcg"],default="hvf")
    args = parser.parse_args()
    os.chdir(Path(__file__).resolve().parents[1])
    if args.action=="start":
        if not 4<=args.cpus<=36:
            parser.error("choose 4..36 CPUs")
        report = start(args.host,args.cpus,args.accel,args.portable)
    else:
        if args.action=="refuel" and args.sponsor:
            args.action+="-"+args.sponsor
        report = manage(args.host,args.action)
    print(json.dumps(report,indent=2))
    if report["status"] in ("offline","busy"):
        sys.exit(1)
