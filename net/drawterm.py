"""Local 9P display for pair.py, following the native A2 drawterm -D probe."""
import contextlib
from concurrent.futures import ThreadPoolExecutor
import json
from pathlib import Path
import socket
import struct
import subprocess
import tempfile
import time


def string(s):
    b = s.encode()
    return struct.pack("<H", len(b)) + b


class Screen:
    """One synchronous conversation. No guest-supplied 9P messages or paths."""

    def __init__(self, sock):
        self.sock = sock
        self.limit = 65536
        self.send(100, struct.pack("<I", self.limit) + string("9P2000"), 65535)
        # Cocoa can emit console bytes before the device export owns fd 1.
        # Sync only at startup, on the exact Rversion length, type and NOTAG.
        expected = struct.pack("<IBH", 19, 101, 65535)
        header = self.exact(7)
        for _ in range(32):
            if header == expected:
                break
            header = header[1:] + self.exact(1)
        if header != expected:
            raise ValueError("missing Drawterm Rversion")
        version = self.exact(12)
        self.limit = min(self.limit, struct.unpack_from("<I", version)[0])
        if version[4:] != string("9P2000"):
            raise ValueError("expected 9P2000")
        self.rpc(104, struct.pack("<II", 1, 0xffffffff) + string("cadet") + string(""))
        self.attach()

    def attach(self):
        self.open(2, "dev/draw/new")
        fields = self.read(2, 144).decode().split()
        if len(fields) != 12 or fields[2] != "a8r8g8b8":
            raise ValueError(f"unexpected draw control record {fields}")
        self.open(3, f"dev/draw/{int(fields[0])}/data")
        self.x, self.y, x1, y1 = map(int, fields[4:8])
        self.w, self.h = x1-self.x, y1-self.y
        self.rows = (self.limit - 23 - 21) // max(1, 4*self.w)
        if not (0 < self.w <= 4096 and 0 < self.h <= 4096 and self.rows):
            raise ValueError("unsupported display size or 9P message limit")
        self.last = None

    def exact(self, size):
        buf = bytearray()
        while len(buf) < size:
            try:
                part = self.sock.recv(size-len(buf))
            except socket.timeout as err:
                raise TimeoutError(f"Drawterm timed out after {len(buf)} of {size} bytes") from err
            if not part:
                raise EOFError("drawterm closed the connection")
            buf.extend(part)
        return bytes(buf)

    def send(self, kind, body, tag):
        self.sock.sendall(struct.pack("<IBH", len(body)+7, kind, tag) + body)

    def reply(self):
        size, reply, received = struct.unpack("<IBH", self.exact(7))
        if not 7 <= size <= self.limit:
            raise ValueError("invalid 9P header")
        data = self.exact(size-7)
        if reply == 107:
            raise RuntimeError(data[2:].decode(errors="replace"))
        return received, reply, data

    def rpc(self, kind, body, tag=1):
        self.send(kind, body, tag)
        received, reply, data = self.reply()
        if received != tag or reply != kind+1:
            raise ValueError("unexpected 9P reply")
        return data

    def open(self, fid, path, mode=2):
        parts = path.split("/")
        walked = self.rpc(110, struct.pack("<IIH", 1, fid, len(parts)) +
                          b"".join(map(string, parts)))
        if struct.unpack_from("<H", walked)[0] != len(parts):
            raise ValueError("incomplete walk to draw device")
        self.rpc(112, struct.pack("<IB", fid, mode))

    def read(self, fid, size):
        value = self.rpc(116, struct.pack("<IQI", fid, 0, size))
        if len(value) != size+4 or struct.unpack_from("<I", value)[0] != size:
            raise EOFError("short draw read")
        return value[4:]

    def write(self, data):
        reply = self.rpc(118, struct.pack("<IQI", 3, 0, len(data)) + data)
        if reply != struct.pack("<I", len(data)):
            raise EOFError("short draw write")

    def strips(self, pixels):
        for y in range(0, self.h, self.rows):
            end = min(self.h, y+self.rows)
            rect = struct.pack("<Iiiii", 0, self.x, self.y+y, self.x+self.w, self.y+end)
            yield rect, pixels[4*self.w*y:4*self.w*end]

    def paint(self, program, state):
        pixels = subprocess.check_output([program, str(self.w), str(self.h), state])
        self.present(pixels)

    def present(self, pixels):
        if len(pixels) != 4*self.w*self.h:
            raise ValueError("incomplete frame")
        previous = dict(self.strips(self.last)) if self.last else {}
        for rect, data in self.strips(pixels):
            if previous.get(rect) != data:
                self.write(b"y"+rect+data)
        self.write(b"v")
        self.last = pixels

    def verify(self):
        for rect, data in self.strips(self.last):
            self.write(b"r"+rect)
            if self.read(3, len(data)) != data:
                raise ValueError("drawterm readback differs from the rendered frame")
        print(f"PASS Drawterm readback {self.w}x{self.h} via /dev/draw")


@contextlib.contextmanager
def window(binary, cls=Screen):
    with tempfile.TemporaryDirectory(prefix="keel-view-") as root:
        host, child = socket.socketpair()
        with host, child, subprocess.Popen([binary, "-D", "-r", root],
                                            stdin=child, stdout=child) as proc:
            child.close()
            host.settimeout(5)
            try:
                yield cls(host)
            finally:
                host.close()
                if proc.poll() is None:
                    proc.terminate()
                try:
                    proc.wait(timeout=3)
                except subprocess.TimeoutExpired:
                    proc.kill()


@contextlib.contextmanager
def monitor(binary):
    # Keep window startup and screen traffic off the guest deadline path.
    with tempfile.TemporaryDirectory(prefix="keel-monitor-") as tmp, window(binary) as screen:
        program = Path(tmp)/"render"
        subprocess.run(["cc", "-fobjc-arc", "-framework", "Cocoa", "-Wall", "-Werror",
                        "net/monitor.m", "-o", program], check=True)
        state = {"client": {}, "server": {}, "replies": 0}
        pending = []
        with ThreadPoolExecutor(max_workers=1) as queue:
            def update(side, fields):
                event = fields[0]
                node = state[side]
                if event == "ready":
                    node["cpus"] = int(fields[3])
                elif event == "clerk":
                    node["clerk"] = int(fields[2])
                elif event == "quiet":
                    node.update(idle=int(fields[1]), alarms=int(fields[2]))
                elif event == "recovered":
                    state["debit"] = int(fields[fields.index("reserve-ticks")+1])
                elif event == "exhausted":
                    state["app"] = "Waiting for credit"
                elif event == "refueled":
                    state["app"] = "Resumed"
                elif event == "collected":
                    state["replies"] = int(fields[1])
                elif event == "discarded":
                    state["lost"] = True
                elif event == "closed":
                    node["closed"] = True
                else:
                    return
                pending.append(queue.submit(screen.paint, program, json.dumps(state)))

            yield update
            for frame in pending:
                frame.result()
        screen.verify()
        time.sleep(2)
