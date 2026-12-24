#!/usr/bin/env python3
"""Two independently sized Keel guests. Only the Ethernet relay uses host UDP.
SSH carries test commands, startup parameters and observations.
"""
import argparse
import contextlib
import json
import hmac
import os
from pathlib import Path
import secrets
import select
import socket
import struct
import subprocess
import sys
import tempfile
import threading
import zlib


def require(ok, message):
    if not ok:
        raise RuntimeError(message)


def read_line(process):
    ready, _, _ = select.select([process.stdout], [], [], 20)
    require(ready, "control endpoint timed out")
    line = process.stdout.readline()
    require(line, "control endpoint closed")
    return line.decode().rstrip("\r\n")


def write_line(process, command):
    process.stdin.write(command.encode() + b"\n")
    process.stdin.flush()


def stop(process):
    with contextlib.suppress(BrokenPipeError):
        process.stdin.close()
    try:
        process.wait(timeout=10)
    except subprocess.TimeoutExpired:
        process.terminate()
        process.wait(timeout=5)
    process.stdout.close()


def read_exact(stream, size):
    data = bytearray()
    while len(data) < size:
        buf = stream.recv(size - len(data))
        if not buf:
            raise EOFError
        data.extend(buf)
    return bytes(data)


def checksum(data):
    data += b"\0" * (len(data) % 2)
    total = sum(struct.unpack("!%dH" % (len(data) // 2), data))
    while total >> 16:
        total = (total & 65535) + (total >> 16)
    return total == 65535


def observe(frame, request, index, station=False):
    # Verify the guest's bytes without rewriting anything on either path.
    require(60 <= len(frame) <= 1514, "bad Ethernet frame length")
    client, server = bytes.fromhex("020000000001"), bytes.fromhex("525400cade01")
    mac = server + client if request else client + server
    ips = "192.0.2.1", "192.0.2.2"
    addresses = b"".join(map(socket.inet_aton, ips if request else reversed(ips)))
    require(frame[:14] == mac + b"\x08\x00", "unexpected link addresses")
    ip = frame[14:34]
    size = int.from_bytes(ip[2:4], "big")
    require(ip[0] == 69 and ip[9] == 17 and ip[12:] == addresses and checksum(ip)
            and 28 <= size <= len(frame)-14, "invalid IPv4 envelope")
    udp = frame[34:14+size]
    src, dst, length, check = struct.unpack("!4H", udp[:8])
    service = dst if request else src
    require(service in (7000, 7001) or (station and service==7002), "unknown service")
    ports = 40000 + (index + 1) % 20000, service if station else (7000 if index else 7001)
    require((src, dst) == (ports if request else ports[::-1]) and length == len(udp)
            and check and checksum(addresses + b"\x00\x11" + udp[4:6] + udp),
            "unexpected UDP ports, length or checksum")
    return [src, dst, length - 8, zlib.crc32(frame)]


# The resident link can change durable data. Keep the attachment key on
# the SSH control channel. Authenticate direction and frame metadata too.
def signed(key, direction, packet):
    return hmac.digest(key, direction + packet, "sha256") + packet


def verified(key, direction, packet):
    tag, body = packet[:32], packet[32:]
    if hmac.compare_digest(tag, hmac.digest(key, direction + body, "sha256")):
        return body


# At most two carrier datagrams per Ethernet frame. Even the larger
# part fits in a 1280-byte path MTU with the 32-byte tag and IPv4/UDP.
PART = 1200
HEADER = struct.Struct("!QHB")
# These route setup markers are shorter than any carrier header.
HELLO, READY = b"hello", b"ready"


def pieces(index, frame):
    require(60 <= len(frame) <= 1514, "invalid station frame size")
    for start in range(0, len(frame), PART):
        yield HEADER.pack(index, len(frame), start//PART) + frame[start:start+PART]


class Assembly:
    """One incomplete frame. A missing piece is loss, never a short frame."""
    def __init__(self):
        self.index, self.length = 0, 0
        self.parts = {}

    def accept(self, packet):
        if len(packet) < HEADER.size:
            return None
        index, length, part = HEADER.unpack_from(packet)
        if (index != self.index or not 60 <= length <= 1514 or
                self.length not in (0, length) or part*PART >= length):
            return None
        body = packet[HEADER.size:]
        if len(body) != min(PART, length-part*PART):
            return None
        self.length = length
        self.parts.setdefault(part, body)
        if len(self.parts) * PART < length:
            return None
        frame = self.parts[0] + self.parts.get(1, b"")
        self.length = 0
        self.parts.clear()
        self.index += 1
        return frame


class Relay:
    """Relay opaque QEMU frames on one connected, ephemeral UDP socket."""

    def __init__(self, stream, link, token, client, drop, station=False, resident=False):
        self.resident = resident
        self.stream, self.link = stream, link
        self.token, self.client = token, client
        self.station = station
        # A live session keeps just a count and a rolling frame checksum
        # per direction. The scripted pair retains its short transcript.
        self.tx, self.rx = ((0, 0), (0, 0)) if station else ([], [])
        self.failure = None
        self.drop_at = 3 if drop else None
        self.discarded = threading.Event()
        self.delivered = threading.Condition()
        self.arrivals = 0

    def record(self, frame, outgoing):
        trace = self.tx if outgoing else self.rx
        request = self.client == outgoing
        if not self.station:
            trace.append(observe(frame, request, len(trace)))
            return
        count, crc = trace
        observe(frame, request, count, True)
        updated = (count+1, zlib.crc32(frame, crc))
        if outgoing:
            self.tx = updated
        else:
            self.rx = updated
        return count

    def run(self):
        assembly = Assembly()
        try:
            while True:
                inputs, _, _ = select.select([self.stream, self.link], [], [])
                if self.stream in inputs:
                    n, = struct.unpack("!I", read_exact(self.stream, 4))
                    require(60 <= n <= 1514, "invalid QEMU frame")
                    frame = read_exact(self.stream, n)
                    index = self.record(frame, True)
                    for packet in pieces(index, frame) if self.station else (frame,):
                        self.link.send(signed(self.token,b"request",packet)
                                       if self.resident else self.token + packet)
                if self.link in inputs:
                    packet = self.link.recv(65535)
                    if self.resident:
                        frame = verified(self.token,b"reply",packet)
                        if frame is None:
                            continue
                    else:
                        if not packet.startswith(self.token):
                            continue
                        frame = packet[len(self.token):]
                    if self.station:
                        frame = assembly.accept(frame)
                        if frame is None:
                            continue
                    self.record(frame, False)
                    # Optional fault on the last request, before device RX.
                    if (self.rx[0] if self.station else len(self.rx)) == self.drop_at:
                        self.discarded.set()
                        continue
                    self.stream.sendall(struct.pack("!I", len(frame)) + frame)
                    if self.station and self.client:
                        with self.delivered:
                            self.arrivals = self.rx[0]
                            self.delivered.notify_all()
        except EOFError:
            pass
        except Exception as exc:
            self.failure = exc
            print("relay:", exc, file=sys.stderr)


@contextlib.contextmanager
def owner(root, role, accel, cpus, message=None, initial=False, station=False):
    """Launch a single guest and issue serial commands independently of its NIC."""
    with contextlib.ExitStack() as stack:
        stream, inherited = socket.socketpair()
        stack.enter_context(stream)
        stack.enter_context(inherited)
        env = dict(os.environ, CADET_ACCEL=accel, CADET_PAIR_ROLE=role, CADET_CPUS=str(cpus),
                   CADET_PAIR_FD=str(inherited.fileno()),
                   CADET_PAIR_PROFILE="network" if initial else "native")
        if message is not None:
            env["CADET_PAIR_TEXT"] = message
        env.pop("CADET_PAIR_STATION", None)
        if station:
            env["CADET_PAIR_STATION"] = "1"
        script = "net/station.fnl" if station else "net/pair.fnl"
        process = subprocess.Popen(["build/spaces/cadet", root, script],
                                   pass_fds=(inherited.fileno(),), env=env,
                                   stdin=subprocess.PIPE, stdout=subprocess.PIPE)
        inherited.close()

        def control(command):
            if command != "ready":
                write_line(process, command)
            return read_line(process)

        try:
            yield stream, control
        finally:
            stop(process)


@contextlib.contextmanager
def guest(link, token, role, accel, cpus, message=None, drop=False, initial=False, station=False):
    with tempfile.TemporaryDirectory(prefix="keel-space-") as root:
        with owner(root, role, accel, cpus, message, initial, station) as (stream, control):
            relay = Relay(stream, link, token, role == "client", drop, station)
            thread = threading.Thread(target=relay.run, daemon=True)
            thread.start()

            def step(command):
                if command == "discarded":
                    require(relay.discarded.wait(5), "third request never reached the receiving Mac")
                result = control(command)
                if relay.failure:
                    raise relay.failure
                return dict(result=result, tx=list(relay.tx), rx=list(relay.rx))

            yield step
        thread.join(timeout=3)


def output(data):
    print(json.dumps(data), flush=True)


def server(accel):
    # The SSH connection supplies the interface addresses. Each socket
    # accepts traffic only from the exact address and port of its peer.
    addresses = os.environ.get("SSH_CONNECTION", "127.0.0.1 0 127.0.0.1 0").split()
    client_ip, server_ip = addresses[0], addresses[2]
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as link:
        link.bind((server_ip, 0))
        output([client_ip, server_ip, link.getsockname()[1]])
        port, token, drop, cpus, initial, *options = json.loads(input())
        station = options == ["station"]
        require(not options or (station and initial and not drop), "invalid station profile")
        link.connect((client_ip, port))
        with guest(link, bytes.fromhex(token), "server", accel, cpus, drop=drop,
                   initial=initial, station=station) as step:
            output(step("ready"))
            for command in sys.stdin:
                command = command.strip()
                output(step(command))
                if command == "finish":
                    break


def exercise(local, remote, drop, pause, system, display, initial):
    def step(side, command, expected):
        result = (local if side == "client" else remote)(command)
        line = result["result"]
        print(side, line, flush=True)
        require(line.split("\t")[0] == expected, "unexpected guest response")
        if display:
            display(side, line.split("\t"))
        return result

    a = step("client", "ready", "ready")
    b = step("server", "ready", "ready")
    require(a["result"].split("\t")[1] != b["result"].split("\t")[1], "same boot")
    if system:
        step("server", "limit", "limited")
    step("client", "send", "sent")
    if system:
        step("client", "waiting", "pending")
        step("server", "recover", "recovered")
    step("server", "stalled", "exhausted")
    step("client", "waiting", "pending")
    if not initial:
        for side in ("client", "server"):
            step(side, "clerk", "clerk")
    a = step("client", "quiet", "quiet")
    b = step("server", "quiet", "quiet")
    require(len(a["tx"]) == 1 and a["tx"] == b["rx"] and not a["rx"] and not b["tx"],
            "expected one request and no reply while out of credit")
    if pause:
        input("Receiver suspended. Press Return to fund its application and collect the reply. ")
        step("client", "waiting", "pending")
    step("server", "renew", "refueled")
    step("client", "collect", "collected")
    step("client", "echo", "sent")
    step("client", "collect-echo", "collected")
    if drop:
        step("client", "drop", "sent")
        step("server", "discarded", "discarded")
        step("client", "unanswered", "pending")
    for side in ("client", "server"):
        step(side, "quiet", "quiet")
    a = step("client", "finish", "closed")
    b = step("server", "finish", "closed")
    require(a["tx"] == b["rx"] and a["rx"] == b["tx"] and
            len(a["tx"]) == 2+int(drop) and len(a["rx"]) == 2, "missing or duplicated frame")
    for request, reply in zip(a["tx"], a["rx"]):
        print("UDP %s -> %s, %s bytes, frame CRCs %08x / %08x" %
              (*request[:3], request[3], reply[3]))
    if drop:
        print("PASS third request dropped before guest RX, sender still pending")
    if system:
        print("PASS receiver refueled from recovery reserve before the period boundary")
    if initial:
        print("PASS two initial-actor guests, two replies, idle grants unchanged, no retransmission")
    else:
        print("PASS two guests, two replies, no retransmission or periodic idle alarm")


@contextlib.contextmanager
def connection(host, accel, portable, cpus, initial, drop=False, station=False):
    if host:
        from pair_bundle import deploy
        process = deploy(host, accel, portable, initial=initial, station=station)
    else:
        env = dict(os.environ)
        env.pop("SSH_CONNECTION", None)
        process = subprocess.Popen([sys.executable, "-u", __file__, "--server",
                                   "--accel", accel], env=env,
                                   stdin=subprocess.PIPE, stdout=subprocess.PIPE)
    try:
        src, dst, port = json.loads(read_line(process))
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as link:
            link.bind((src, 0))
            link.connect((dst, port))
            token = secrets.token_bytes(16)
            options = [link.getsockname()[1], token.hex(), drop, cpus, initial]
            if station:
                options.append("station")
            write_line(process, json.dumps(options))

            def remote(command):
                if command != "ready":
                    write_line(process, command)
                return json.loads(read_line(process))

            yield link, token, remote
    finally:
        stop(process)
    require(process.returncode == 0, "receiver did not exit cleanly")


def run(args, display=None):
    with connection(args.host, args.accel, args.portable, args.peer_cpus,
                    args.initial, args.drop) as (link, token, remote):
        with guest(link, token, "client", args.accel, args.cpus, args.message, initial=args.initial) as local:
            exercise(local, remote, args.drop, args.pause, args.system, display, args.initial)


if __name__ == "__main__":
    os.chdir(Path(__file__).resolve().parent.parent)
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("host", nargs="?", help="SSH host, defaults to local loopback")
    parser.add_argument("--accel", choices=["hvf", "tcg"], default="hvf")
    parser.add_argument("--cpus", type=int, default=os.getenv("CADET_CPUS","4"), help="client vCPUs (4..36, default CADET_CPUS or 4)")
    parser.add_argument("--peer-cpus", type=int, default=os.getenv("CADET_PEER_CPUS",os.getenv("CADET_CPUS","4")), help="server vCPUs (default CADET_PEER_CPUS, CADET_CPUS or 4)")
    parser.add_argument("--message", default="Hello from Keel!")
    parser.add_argument("--drop", action="store_true", help="discard a third request before guest RX")
    parser.add_argument("--drawterm", metavar="PATH", help="show live receipts in local Cocoa drawterm -D")
    parser.add_argument("--initial", action="store_true", help="use the desktop SPARK kernel on both guests")
    parser.add_argument("--system", action="store_true",
                        help="exhaust receiver dispatch credit and recover before application delivery")
    parser.add_argument("--pause", action="store_true", help="wait for Return before refueling")
    parser.add_argument("--portable", action="store_true", help="include a temporary Homebrew QEMU")
    parser.add_argument("--server", action="store_true", help=argparse.SUPPRESS)
    args = parser.parse_args()
    if not (4 <= args.cpus <= 36 and 4 <= args.peer_cpus <= 36):
        parser.error("choose 4..36 vCPUs per guest")
    if args.initial and (args.system or args.drawterm):
        parser.error("--system and the clerk receipt viewer require the clerk guest")
    if args.server:
        server(args.accel)
    else:
        if not args.message.isascii() or not args.message.isprintable() or len(args.message) > 1200:
            parser.error("supply up to 1200 printable ASCII characters")
        subprocess.run(["./spaces/repl.sh", "--build"], check=True)
        if args.drawterm:
            from drawterm import monitor
            with monitor(args.drawterm) as display:
                run(args, display)
        else:
            run(args)
