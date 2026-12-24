"""One headless Station, with a private owner console and per-attachment UDP links."""
import argparse
from shared import volume
import fcntl
import json
import os
from pathlib import Path
import secrets
import select
import socket
import struct
import sys
import tempfile
import zlib

from pair import signed, verified, Assembly, HELLO, READY, observe, output, owner, pieces, read_exact, require

HOME = Path.home()/".cadet-station"
CLIENT = bytes.fromhex("020000000001")
LIMIT = 8


class Route:
    def __init__(self, link):
        self.link = link
        self.token = secrets.token_bytes(16)
        self.verified = False
        self.assembly = Assembly()
        self.rx = self.tx = (0, 0)
        self.pending = None


class Switch:
    """Only the guest produces replies. A return address belongs to one request."""
    def __init__(self):
        self.serial = 1
        self.waiting = {}
        self.peak = self.late = 0

    def admit(self, route, packet):
        # A route is usable only after a small exchange in both directions.
        # Setup has no frame index and cannot consume a guest grant.
        body = verified(route.token,b"request",packet)
        if body == HELLO:
            route.link.send(signed(route.token,b"reply",READY))
            route.verified = True
            return
        if not route.verified or route.pending or body is None:
            return
        frame = route.assembly.accept(body)
        if frame is None:
            return
        count, crc = route.rx
        observe(frame, True, count, True)
        # Clients can have identical MACs, IPs, UDP source ports and data.
        # Replace only the Ethernet source. The guest replies to that MAC.
        require(self.serial < (1 << 40)-1, "return addresses exhausted")
        self.serial += 1
        address = b"\x02" + self.serial.to_bytes(5, "big")
        route.rx = count+1, zlib.crc32(frame, crc)
        route.pending = address
        self.waiting[address] = route
        self.peak = max(self.peak, len(self.waiting))
        return frame[:6] + address + frame[12:]

    def detach(self, route):
        if route.pending:
            del self.waiting[route.pending]
            route.pending = None

    def deliver(self, frame):
        route = self.waiting.get(frame[:6])
        if route is None:
            self.late += 1
            return
        frame = CLIENT + frame[6:]
        count, crc = route.tx
        observe(frame, False, count, True)
        self.detach(route)
        route.tx = count+1, zlib.crc32(frame, crc)
        for packet in pieces(count, frame):
            route.link.send(signed(route.token,b"reply",packet))


def send(conn, value):
    conn.sendall(json.dumps(value).encode()+b"\n")


class Station:
    def __init__(self, stream, control):
        self.stream, self.control = stream, control
        self.ready = control("ready")
        state, boot, pid, cpus = self.ready.split("\t")
        require(state=="ready", "Station did not boot")
        self.boot = f"b{int(boot):024x}"
        self.pid, self.cpus = int(pid), int(cpus)
        self.switch = Switch()
        self.consoles, self.links = {}, {}
        self.peak = 0
        self.running = True

    def status(self, action="status"):
        fields = self.control(action).split("\t")
        require(fields[0]=="report" and f"b{int(fields[1]):024x}"==self.boot, "wrong Station boot")
        received, frames, irqs, hz, *left = map(int, fields[2:])
        names = ("nic","ipv4","udp","application")
        report = self.control("volume").split()
        if not report and not left[-1]:
            report = ["opening","0","0","0","0","pending"]
        require(len(report)==6, f"guest volume failed to open: {report}")
        identity, cursor, reads, writes, flushes, version = report
        issued, credit, recoveries, *rows = map(int,self.control("book").split())
        require(len(rows)==20 and credit<=issued,"invalid guest ledger report")
        accounts = {}
        for i,name in enumerate(names):
            funded, spent, lost, held, attempt = rows[5*i:5*i+5]
            require(funded>=spent+lost+held and attempt>0,"unbalanced guest account")
            accounts[name] = dict(sponsor="service" if i==3 else "interface",
                                  funded=funded, spent=spent, forfeited=lost, held=held,
                                  available=funded-spent-lost-held, attempt=attempt)
        return dict(status="running", boot=self.boot,
                    ledger=dict(source="guest",unit="ns",accounts=accounts),
                    bookkeeper=dict(issued_ticks=issued,remaining_ticks=credit,
                                    recovery_grants=recoveries,frequency=hz), pid=self.pid, cpus=self.cpus,
                    space=identity, cursor=int(cursor), sqlite=version,
                    disk=dict(reads=int(reads),writes=int(writes),flushes=int(flushes)),
                    clients=len(self.links), peak_clients=self.peak,
                    pending=len(self.switch.waiting), peak_pending=self.switch.peak,
                    late=self.switch.late, received=received, frames=frames, irqs=irqs,
                    remaining_ms={k:round(v*1000/hz,6) for k,v in zip(names,left)})

    def close(self, conn):
        file, route = self.consoles.pop(conn)
        if route:
            self.switch.detach(route)
            del self.links[route.link]
            route.link.close()
        file.close()
        conn.close()

    def command(self, conn):
        file, route = self.consoles[conn]
        line = file.readline(1024)
        if not line:
            return False
        request = json.loads(line)
        action = request["action"]
        if route:
            if action == "detach":
                send(conn, dict(status="detached",boot=self.boot))
                return False
            if action != "sample":
                raise ValueError("unexpected client operation")
            send(conn, dict(result=self.control("sample"), tx=route.tx, rx=route.rx,
                            pieces=list(route.assembly.parts)))
            return True
        if action == "attach" and len(self.links) < LIMIT:
            link = socket.socket(socket.AF_INET,socket.SOCK_DGRAM)
            try:
                link.bind((request["server"],0))
                link.connect((request["client"],request["port"]))
                route = Route(link)
            except Exception:
                link.close()
                raise
            self.links[link] = conn
            self.consoles[conn] = file,route
            self.peak = max(self.peak, len(self.links))
            send(conn,dict(result=self.ready, port=link.getsockname()[1], token=route.token.hex()))
            return True
        if action in ("status","refuel","refuel-interface","refuel-service"):
            send(conn,self.status(action))
        elif action == "stop" and not self.links:
            receipt = self.control("finish")
            require(receipt.startswith("closed\t"), "receiver settlement failed")
            self.running = False
            send(conn,dict(status="stopped",boot=self.boot,receipt=receipt))
        else:
            send(conn,dict(status="busy",clients=len(self.links),limit=LIMIT))
        return False

    def run(self, listener):
        try:
            while self.running:
                ready,_,_ = select.select([listener,self.stream,*self.links,*self.consoles],[],[])
                for conn in ready:
                    if conn == listener:
                        client,_ = listener.accept()
                        client.settimeout(3)
                        self.consoles[client] = client.makefile("rb"),None
                    elif conn == self.stream:
                        size, = struct.unpack("!I", read_exact(conn,4))
                        require(60<=size<=1514, "invalid VirtIO frame size")
                        frame = read_exact(conn,size)
                        try:
                            self.switch.deliver(frame)
                        except OSError:
                            pass  # disconnected or unreachable UDP peer
                    elif conn in self.links:
                        control = self.links[conn]
                        route = self.consoles[control][1]
                        try:
                            frame = self.switch.admit(route,conn.recv(2048))
                        except (OSError,RuntimeError):
                            self.close(control)
                            continue
                        if frame:
                            self.stream.sendall(struct.pack("!I",len(frame))+frame)
                    elif conn in self.consoles:
                        try:
                            if self.command(conn):
                                continue
                        except (OSError,ValueError,KeyError,TypeError):
                            pass
                        self.close(conn)
                    if not self.running:
                        break
        finally:
            for conn in list(self.consoles):
                self.close(conn)


def serve(root, cpus, accel):
    os.umask(0o077)
    root.mkdir(mode=0o700,parents=True,exist_ok=True)
    with (root/"running.lock").open("a") as lock:
        fcntl.flock(lock,fcntl.LOCK_EX | fcntl.LOCK_NB)
        runtime = Path(__file__).resolve().parents[1]
        os.chdir(runtime)
        os.environ["PATH"] = f"{runtime}/bin:/opt/homebrew/bin:/usr/local/bin:" + os.environ["PATH"]
        os.environ["CADET_RESIDENT"] = "1"
        path = root/"control"
        os.environ["CADET_STATION_VOLUME"] = volume(root)
        os.environ["CADET_STATION_BOOK"] = volume(root,book=True)
        with tempfile.TemporaryDirectory(prefix="boot-",dir=root) as collection, \
             owner(collection, "server", accel, cpus, initial=True, station=True) as (stream, control):
            station = Station(stream,control)
            with socket.socket(socket.AF_UNIX) as listener:
                if path.is_socket():
                    path.unlink()
                listener.bind(str(path))
                listener.listen(LIMIT+2)
                try:
                    output(station.status())
                    station.run(listener)
                except EOFError:
                    sys.exit("Station guest stopped before settlement")
                finally:
                    path.unlink()


def proxy(root, action):
    """Only an SSH login to the owner account can open this local console."""
    with socket.socket(socket.AF_UNIX) as conn, conn.makefile("rb") as reply:
        try:
            conn.connect(str(root/"control"))
        except (ConnectionRefusedError, FileNotFoundError):
            output(dict(status="offline"))
            return
        if action != "attach":
            send(conn,dict(action=action))
            output(json.loads(reply.readline()))
            return
        addresses = os.environ.get("SSH_CONNECTION","127.0.0.1 0 127.0.0.1 0").split()
        client,server = addresses[0], addresses[2]
        output([client,server])
        commands = os.fdopen(0,"rb",buffering=0,closefd=False)
        port = int(commands.readline(32))
        send(conn,dict(action=action,client=client,server=server,port=port))
        response = json.loads(reply.readline())
        output(response)
        if "token" not in response:
            return
        # No guest polling. An abandoned SSH route can retain a slot for
        # at most two minutes after the last client heartbeat.
        while True:
            ready,_,_ = select.select([conn,commands],[],[],120)
            if not ready or conn in ready:
                return
            command = commands.readline(32).decode().strip()
            if command=="alive":
                continue
            if command not in ("sample","detach"):
                return
            send(conn,dict(action=command))
            output(json.loads(reply.readline()))
            if command=="detach":
                return


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("action",choices=["serve","status","refuel","refuel-interface","refuel-service","stop","attach"])
    parser.add_argument("--root",type=Path,default=HOME)
    parser.add_argument("--cpus",type=int,default=4)
    parser.add_argument("--accel",choices=["hvf","tcg"],default="hvf")
    args = parser.parse_args()
    if args.action=="serve":
        serve(args.root,args.cpus,args.accel)
    else:
        proxy(args.root,args.action)
