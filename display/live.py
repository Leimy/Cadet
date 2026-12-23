"""One private control socket to a diskless native display guest."""
from contextlib import contextmanager
from math import isqrt
import os
import re
import socket
import struct
import subprocess
import time

ACTORS = ("display", "clock", "simulation")
STATUS = ("ok", "funded", "unfunded", "active", "duplicate", "conflict", "retired", "restarted",
          "stale", "busy", "reserved", "returned", "consumed", "compacted", "full")
DIRECT, RESERVE, GIVE, SURRENDER, COMPACT, INSPECT = range(6)
COMMAND = struct.Struct("<QQ41s41s6x4Q")
REPORT = struct.Struct("<11Q40s")
VIEW = struct.Struct("<73Q")


def read(sock, size):
    data = bytearray()
    while len(data) < size:
        part = sock.recv(size-len(data))
        if not part:
            raise EOFError("display worker closed the control socket")
        data.extend(part)
    return data


def raster(commands):
    """Expand one guest vector list into one opaque, clipped BGRA tile."""
    pixels = bytearray(b"\x00\x00\x00\xff" * (384*240))
    for v in commands:
        if not v:
            continue
        x, y, end, bottom = v & 511, v >> 9 & 255, v >> 17 & 511, v >> 26 & 255
        if v >> 61 or (v >> 34 & 3) or not (x < end <= 384 and y < bottom <= 240):
            raise ValueError("invalid surface bounds")
        ink = struct.pack("<I", (v >> 36 & 0xffffff) | 0xff000000)
        width = end-x
        if v >> 60:
            if width != bottom-y or width % 2 or width > 40:
                raise ValueError("invalid disc")
            radius = width//2
            for dy in range(-radius, radius):
                span = (isqrt(width**2 - (2*dy+1)**2)+1)//2
                pos = ((y+radius+dy)*384 + x + radius)*4
                pixels[pos-span*4:pos+span*4] = ink*(2*span)
        else:
            row = ink*width
            for j in range(y, bottom):
                pos = (j*384+x)*4
                pixels[pos:pos+len(row)] = row
    return bytes(pixels)


@contextmanager
def guest(ledger, mode="hvf", cpus=None):
    if cpus is None:
        cpus = int(os.getenv("CADET_CPUS", "4"))
    if not 4 <= cpus <= 36:
        raise ValueError("choose 4..36 CPUs")
    host, child = socket.socketpair()
    with host, child:
        worker = subprocess.Popen(["build/storage/store", "display", ledger, mode, str(cpus)], stdin=child)
        child.close()
        host.settimeout(10)
        try:
            yield Display(host, cpus)
        finally:
            host.close()  # EOF retires all actors and settles the SQLite holds.
            if worker.wait(timeout=12):
                raise RuntimeError("display shutdown failed, check sponsor balances")


class Display:
    def __init__(self, link, requested):
        self.link = link
        magic, self.hz, self.pid, self.cpus = struct.unpack("<4Q", read(link, 32))
        if magic != 0x434144455410 or not self.hz or self.cpus != requested:
            raise ValueError("unexpected display guest, rebuild with ./storage/host.sh")
        self.boot = "b" + os.urandom(12).hex()
        self.retired = set()
        self.generation = [0, 0, 0]
        self.sponsors = ["-"]*3
        self.remaining = [0]*3
        self.names = [None]*3
        self.sequences = [0]*3
        self.frames = [None]*3
        self.blocked = False
        self.due = None

    def exchange(self, slot, value=0, sponsor="", ref="", generations=None, op=DIRECT, epoch=1):
        target = self.generation[1:] if generations is None else generations
        self.link.sendall(COMMAND.pack(slot, value, sponsor.encode(), ref.encode(), *target, op, epoch))
        status, attempt, blocked, *left, serial, size, clock, simulation, self.epoch, ticket = REPORT.unpack(
            read(self.link, REPORT.size))
        self.ticket = ticket.rstrip(b"\0").decode() or "-"
        actual = [0, clock, simulation]
        expected = self.generation.copy()
        if status == 7:
            expected[value] += 1
        if actual != expected:
            raise ValueError("unexpected display generation")
        self.generation = actual
        self.blocked = bool(blocked)
        if not self.blocked:
            self.remaining = left
        if status == 1:
            self.sponsors[slot] = sponsor
        self.sequences[0] = serial
        if size:
            if size != VIEW.size*2:
                raise ValueError("wrong frame length")
            payload = read(self.link, size)
            for i, (seq, *words) in enumerate(VIEW.iter_unpack(payload), 1):
                if seq >> 32 != self.generation[i]:
                    continue  # a late frame can never repaint a new execution
                seq &= 0xffffffff
                if seq < self.sequences[i]:
                    raise ValueError("old surface")
                if i not in self.retired and seq > self.sequences[i]:
                    self.frames[i] = raster(words)
                    self.sequences[i] = seq
        return STATUS[status], attempt

    def tick(self, seconds=None):
        started = time.monotonic()
        if seconds is None:
            now = time.localtime()
            seconds = now.tm_hour*3600 + now.tm_min*60 + min(now.tm_sec, 59)
        mask = int(bool(self.names[1])) + 2*int(bool(self.names[2]))
        running = any(self.names[i] and self.remaining[i] for i in (1, 2))
        self.exchange(4, seconds + mask*86400)
        if self.blocked:
            self.due = time.monotonic()+0.2
        elif not self.remaining[0] or not running:
            self.due = None
        else:
            # One extra turn collects the last acknowledged ticket after expiry.
            fast = self.names[2] and self.remaining[2]
            # Count guest + presentation work toward the frame period.
            # A late frame never creates a backlog of missed ticks.
            self.due = started + (1/60 if fast else 0.5)

    def control(self, text):
        parts = text.split()
        if not all(re.fullmatch("[a-z][a-z0-9-]{0,39}", p) or
                   re.fullmatch("[0-9]{1,3}", p) for p in parts):
            return "invalid"
        status, attempt = "ok", 0
        self.epoch, self.ticket = 0, "-"
        # A legacy grant belongs to epoch 1 forever. Never stamp an old
        # message with the ledger's current epoch on arrival.
        epoch = 1
        if parts and parts[0] in ("grant", "give", "reserve", "surrender", "compact"):
            pos = {"grant": 5, "give": 5, "reserve": 4, "surrender": 4, "compact": 2}[parts[0]]
            if len(parts) > pos and re.fullmatch("e[1-9][0-9]{0,18}", parts[pos]):
                epoch = int(parts.pop(pos)[1:])
                if epoch >= 1 << 63:
                    return "invalid"
            elif parts[0] != "grant":
                return "invalid"
        if len(parts) == 2 and parts[0] in ("epoch", "compact"):
            op = INSPECT if parts[0] == "epoch" else COMPACT
            status, attempt = self.exchange(3, sponsor=parts[1], op=op, epoch=epoch)
        elif (len(parts) == 4 and parts[0] in ("reserve", "surrender") and
              parts[2].isdigit() and 1 <= int(parts[2]) <= 250):
            op = RESERVE if parts[0] == "reserve" else SURRENDER
            status, attempt = self.exchange(3, int(parts[2]), parts[1], parts[3], op=op, epoch=epoch)
        elif parts == ["status"]:
            status, attempt = self.exchange(3)
        elif len(parts) >= 2 and parts[1] in ACTORS:
            slot = ACTORS.index(parts[1])
            # A saved display record addresses one execution, even across
            # socket reconnects. A bare name deliberately follows the slot.
            arity = {"grant": 5, "give": 5, "kill": 2, "hide": 2, "restart": 3, "present": 3}.get(parts[0])
            if arity and len(parts) == arity + 2:
                address, parts = parts[-2:], parts[:-2]
                if address != [self.boot, f"g{self.generation[slot]+1}"]:
                    return self.report("stale", 0)
            if parts[0] == "restart" and len(parts)==3 and slot:
                if slot not in self.retired:
                    status = "active"
                elif parts[2] in self.names:
                    return "occupied"
                else:
                    status, attempt = self.exchange(6,slot)
                    if status == "restarted":
                        self.retired.remove(slot)
                        self.sequences[slot] = 0
                        self.frames[slot] = None
                        self.names[slot] = parts[2]
                        self.sponsors[slot] = "-"
            elif slot in self.retired:
                status = "retired"
            elif parts[0] == "kill" and len(parts)==2 and slot:
                status, attempt = self.exchange(5,slot)
                if status != "retired":
                    raise RuntimeError("missing retirement receipt")
                self.retired.add(slot)
                self.names[slot] = None
                self.frames[slot] = None
            elif parts[0] == "present" and len(parts)==3 and slot:
                if parts[2] in self.names and parts[2] != self.names[slot]:
                    return "occupied"
                self.names[slot] = parts[2]
            elif parts[0] == "hide" and len(parts)==2 and slot:
                self.names[slot] = None
            elif (parts[0] in ("grant", "give") and len(parts)==5 and
                  parts[3].isdigit() and 1 <= int(parts[3]) <= 250):
                op = DIRECT if parts[0] == "grant" else GIVE
                status, attempt = self.exchange(slot, int(parts[3]), parts[2], parts[4], op=op, epoch=epoch)
            else:
                return "invalid"
            self.due = time.monotonic()
        else:
            return "invalid"
        return self.report(status, attempt)

    def report(self, status, attempt):
        rows = [f"{status} {attempt} {self.pid} {int(self.blocked)} {self.cpus} {self.boot} {self.epoch} {self.ticket}"]
        for i, name in enumerate(ACTORS):
            state = self.state(i)
            us = self.remaining[i]*1000000//self.hz
            rows.append(f"{name} {state} {self.names[i] or '-'} {self.sponsors[i]} {us} {self.sequences[i]} {self.generation[i]+1}")
        return "\n".join(rows)

    def state(self, slot):
        if slot in self.retired:
            return "retired"
        if self.blocked:
            return "waiting"
        if self.remaining[slot]:
            return "active"
        return "unfunded" if self.sponsors[slot]=="-" else "exhausted"

    def views(self):
        tiles = {}
        for i in (1, 2):
            if self.names[i] and self.frames[i]:
                state = self.state(i)
                if self.state(0) != "active":
                    state = "paused"
                tiles[self.names[i]] = (state, self.frames[i])
        return tiles
