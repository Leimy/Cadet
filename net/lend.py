"""Exercise the two owner consoles. SSH carries a reservation and a receipt.
The receiver's disposable collection outlives both the first SSH session
and its private copy of the binaries. No account database crosses the link.
"""
import argparse
import json
import os
from pathlib import Path
import re
import secrets
import shutil
import sqlite3
import subprocess
import sys
import tempfile

def send(p, *words):
    p.stdin.write((" ".join(words)+"\n").encode())
    p.stdin.flush()

def read(p, tag):
    fields = p.stdout.readline().decode().split()
    if not fields or fields[0] != tag:
        raise RuntimeError(f"expected {tag}, got {fields}")
    return fields[1:]

def finish(p):
    p.stdin.close()
    if p.wait(timeout=30):
        raise RuntimeError(f"console exited {p.returncode}")

def console(args, path, script, phase, cpus):
    return subprocess.Popen(["build/spaces/cadet", str(path), "net/"+script+".fnl"],
                            env=dict(os.environ, CADET_ACCEL=args.accel,
                                     PHASE=phase, CADET_CPUS=str(cpus)),
                            stdin=subprocess.PIPE,stdout=subprocess.PIPE)

def receiver(args):
    print("ready",flush=True)
    phase,key,n=input().split()
    if not re.fullmatch("[0-9a-f]{32}",key) or not 4<=int(n)<=36:
        raise ValueError("invalid demonstration parameters")
    root=Path(tempfile.gettempdir())/("keel-loan-"+key)
    if phase=="start":
        root.mkdir(mode=0o700)
        (root/"session").write_text(key)
        with console(args,root,"borrow","start",n) as p:
            print("endpoint",*read(p,"endpoint"),flush=True)
            send(p,*input().split())
            count,=read(p,"committed")
            finish(p)
        print("committed",count,flush=True)
        # Wait for EOF without sending the receipt on the first connection.
        if sys.stdin.readline():
            raise RuntimeError("receipt requested on first connection")
        return
    elif phase!="recover":
        raise ValueError("invalid receiver operation")
    if root.is_symlink() or (root/"session").read_text()!=key:
        raise RuntimeError("wrong collection")
    with console(args,root,"borrow","recover",n) as p:
        send(p,input())
        receipt=read(p,"receipt")
        finish(p)
    with sqlite3.connect((root/"sponsors.sqlite").as_uri()+"?mode=ro", uri=True) as db:
        counts=db.execute("SELECT (SELECT count(*) FROM attempts),"
                          "(SELECT count(*) FROM native_runs),(SELECT count(*) FROM funding),"
                          "(SELECT count(*) FROM escrow)").fetchone()
        if counts!=(1,1,0,1):
            raise RuntimeError(f"unexpected receiver accounting {counts}")
    print("receipt",*receipt,flush=True)
    if sys.stdin.readline().strip()=="confirmed "+key:
        shutil.rmtree(root)

def run(args):
    def connect(reconnect=False):
        if args.host:
            from pair_bundle import deploy
            p=deploy(args.host,args.accel,args.portable and not reconnect,loan=True)
        else:
            p=subprocess.Popen([sys.executable,"-Bu",__file__,"--server","--accel",args.accel],
                               stdin=subprocess.PIPE,stdout=subprocess.PIPE)
        read(p,"ready")
        send(p,"recover" if reconnect else "start",key,str(args.peer_cpus))
        return p

    if args.resume:
        root=args.resume
        saved=json.loads((root/"loan.json").read_text())
        key,grant=saved["key"],saved["grant"]
        if saved["host"]!=args.host or not re.fullmatch("[0-9a-f]{32}",key) or not (root/"sqlite.raw").is_file():
            raise ValueError("use the original host and home collection")
    else:
        root=Path(tempfile.mkdtemp(prefix="keel-home-"))
        key=secrets.token_hex(16)
        print("Home collection",root,flush=True)
        with connect() as remote, console(args,root,"lender","reserve",args.cpus) as home:
            peer,=read(remote,"endpoint")
            send(home,peer)
            *grant,count=read(home,"reserved")
            print(f"Home guest {count} CPUs, reserved {grant[-1]} ms for {args.host or 'loopback'}/worker")
            # Save the peer locator before giving it authority to start.
            with (root/"loan.json").open("x") as file:
                json.dump(dict(key=key,grant=grant,host=args.host),file)
                file.flush()
                os.fsync(file.fileno())
            send(remote,*grant)
            n,=read(remote,"committed")
            print(f"Receiver guest {n} CPUs, native receipt committed. Disconnecting before delivery.")
            finish(remote)
            if remote.stdout.read():
                raise RuntimeError("unexpected receipt on first connection")
            send(home,"lost")
            print("After disconnect: held",*read(home,"held"),"ns")
            finish(home)
        if args.pause:
            print(f"To collect later, repeat with --resume {root} in place of --pause")
            return
    if (root/"sponsors.sqlite").exists():
        raise RuntimeError("home guest fell back to a hosted ledger")
    # A new SSH session and two new REPLs. The home guest reopens its
    # raw block volume. The peer does not even need QEMU to reply.
    with connect(True) as remote:
        send(remote,grant[0])
        receipt=read(remote,"receipt")
        if receipt[:6]!=grant:
            raise RuntimeError("wrong remote receipt")
        with console(args,root,"lender","settle",args.cpus) as home:
            send(home,*receipt)
            print("After reboot: settled",*read(home,"settled"))
            finish(home)
        with console(args,root,"lender","replay",args.cpus) as home:
            print("Replayed after second reboot:",*read(home,"replayed"))
            finish(home)
        send(remote,"confirmed",key)
        finish(remote)
    if not args.resume:
        shutil.rmtree(root)
    print("PASS one remote execution, no peer deposits, one home debit, zero outstanding holds")

if __name__=="__main__":
    parser=argparse.ArgumentParser()
    parser.add_argument("host",nargs="?")
    parser.add_argument("--accel",choices=("hvf","tcg"),default="hvf")
    parser.add_argument("--cpus",type=int,default=os.getenv("CADET_CPUS","4"))
    parser.add_argument("--peer-cpus",type=int,default=os.getenv("CADET_PEER_CPUS",os.getenv("CADET_CPUS","4")))
    parser.add_argument("--portable",action="store_true")
    parser.add_argument("--server",action="store_true",help=argparse.SUPPRESS)
    mode=parser.add_mutually_exclusive_group()
    mode.add_argument("--pause",action="store_true",help="stop after the first connection closes")
    mode.add_argument("--resume",type=Path,help="only collect using an existing home test directory")
    args=parser.parse_args()
    if args.resume:
        args.resume=args.resume.resolve()
    if not (4<=args.cpus<=36 and 4<=args.peer_cpus<=36):
        parser.error("choose 4..36 CPUs")
    os.chdir(Path(__file__).resolve().parents[1])
    if args.server:
        receiver(args)
    else:
        run(args)
