"""Drawterm text window for the real Cadet Fennel REPL."""
import argparse
from collections import deque
import codecs
import contextlib
import fcntl
import json
import os
from pathlib import Path
import re
import select
import socket
import struct
import subprocess
import sys
import tempfile
import time

from live import guest
from funding import Funding

from host import BUILD, HERE, W, H, drawterm
sys.path.insert(0, str(HERE.parent/"net"))
from drawterm import Screen, window

ROUTES = (("clock", "watch"), ("simulation", "lab"))


class Desk(Screen):
    """Tags 4 and 5 are always available for mouse and keyboard reads."""
    def __init__(self, sock):
        self.events = deque()
        super().__init__(sock)
        for fid, name in ((4, "mouse"), (5, "kbd")):
            self.open(fid, "dev/"+name, 0)
            self.arm(fid)

    def arm(self, fid):
        self.send(116, struct.pack("<IQI", fid, 0, 49 if fid == 4 else 256), fid)

    def event(self, fid, kind, data):
        if fid not in (4, 5) or kind != 117 or len(data) < 5 or \
                len(data)-4 != struct.unpack_from("<I", data)[0]:
            raise ValueError("bad input device read")
        self.events.append((fid, data[4:]))
        self.arm(fid)

    def reply(self):
        while True:
            msg = super().reply()
            if msg[0] not in (4, 5):
                return msg
            self.event(*msg)

    def resize(self):
        for fid in (3, 2):
            self.rpc(120, struct.pack("<I", fid))
        self.attach()


class Terminal:
    def __init__(self, desk, shell, paper, listener, mode, display=None):
        self.desk, self.shell, self.paper, self.listener = desk, shell, paper, listener
        self.mode = mode
        self.display = display
        self.funding = Funding(self) if display else None
        self.text = self.line = self.killed = ""
        if paper:
            self.cell, = struct.unpack("<I", paper.stdout.read(4))
        self.history, self.index, self.pos, self.scroll = [], 0, 0, 0
        self.surfaces = {}
        self.decode = codecs.getincrementaldecoder("utf-8")("replace")
        self.buffer = b""
        self.ctrl = self.down = False
        self.visible = []
        self.running = True

    def replace(self, line):
        self.line, self.pos = line, len(line)
        self.scroll = 0

    def key(self, ch):
        if self.funding and self.funding.open:
            if ch=="\x1b":
                self.funding.open = False
            return
        if ch in ("\r", "\n"):
            self.text += self.line + "\n"
            if self.line:
                self.history.append(self.line)
            self.index = len(self.history)
            self.shell.stdin.write((self.line+"\n").encode())
            self.shell.stdin.flush()
            self.replace("")
        elif ch == "\x04" and not self.line:
            self.running = False
        elif ch in ("\x15", "\x1b"):
            self.replace("")
        elif ch in ("\uf00e", "\uf800"):
            self.index = max(0, min(len(self.history), self.index+(-1 if ch=="\uf00e" else 1)))
            self.replace(self.history[self.index] if self.index<len(self.history) else "")
        elif ch in ("\uf00f", "\uf013"):
            self.scroll = max(0, self.scroll + (10 if ch=="\uf00f" else -10))
        elif ch in ("\x01", "\uf00d"):
            self.pos = 0
        elif ch in ("\x05", "\uf018"):
            self.pos = len(self.line)
        elif ch == "\x0b" and self.pos < len(self.line):
            self.killed = self.line[self.pos:]
            self.line = self.line[:self.pos]
            self.scroll = 0
        elif ch == "\x19":
            self.line = self.line[:self.pos] + self.killed + self.line[self.pos:]
            self.pos += len(self.killed)
            self.scroll = 0
        elif ch == "\uf011":
            self.pos = max(0, self.pos-1)
        elif ch == "\uf012":
            self.pos = min(len(self.line), self.pos+1)
        elif ch in ("\b", "\x7f") and self.pos:
            self.line = self.line[:self.pos-1] + self.line[self.pos:]
            self.pos -= 1
        elif ch.isprintable():
            self.line = self.line[:self.pos] + ch + self.line[self.pos:]
            self.pos += 1
            self.scroll = 0

    def keyboard(self, data):
        self.buffer += data
        while b"\0" in self.buffer:
            record, self.buffer = self.buffer.split(b"\0", 1)
            ch = record[1:].decode("utf-8", "replace")
            if ch == "\uf017":
                self.ctrl = record[:1] == b"r"
            elif record[:1] == b"r" and len(ch)==1:
                if self.ctrl and ch.isascii() and ch.isalpha():
                    ch = chr(ord(ch.upper())-64)
                self.key(ch)

    def mouse(self, data):
        if data[:1] == b"r":
            self.desk.resize()
            return True
        x, y, buttons = map(int, data[1:].split()[:3])
        x -= self.desk.x
        y -= self.desk.y
        pressed, self.down = not self.down and buttons & 1, bool(buttons & 1)
        if self.funding:
            if pressed and self.funding.click(x,y):
                return True
            if self.funding.open:
                return False
        if buttons & 24:
            self.scroll = max(0, self.scroll+(3 if buttons & 8 else -3))
            return True
        row = (y-59)//21
        if pressed and x < self.split and 0 <= row < len(self.visible):
            prompt = self.visible[row][2]
            if prompt:
                self.replace(prompt)
                return True
        return False

    def panes(self):
        if not self.display:
            return list(self.surfaces)[-2:]
        # A named surface keeps its rectangle even when its writer changes.
        # Offer the remaining rectangles to custom destinations.
        names = [name for _, name in ROUTES]
        routes = self.display.names[1:]
        for i, name in enumerate(routes):
            if name and name not in names:
                free = [j for j,item in enumerate(names) if item not in routes]
                if free:
                    names[i if i in free else free[0]] = name
                else:
                    names.append(name)
        return names

    def paint(self, save=False):
        w, h = self.desk.w, self.desk.h
        self.split = w-416 if w>=770 and h>=586 else w
        columns = max(4, (self.split-50)//self.cell)
        height = max(1, (h-94)//21)
        lines = self.text.expandtabs(4).split("\n")
        before = len(lines[-1])+self.pos
        lines[-1] += self.line
        rows = []
        for line in lines:
            command = line.startswith((">> ", ".. "))
            for start in range(0, max(1, len(line)), columns):
                rows.append((line[start:start+columns],command,line[3:] if command else ""))
        if before == len(lines[-1]) and before and before%columns==0:
            rows.append(("",True,""))
        total = max(0, len(rows)-height)
        self.scroll = min(total, self.scroll)
        start = total-self.scroll
        self.visible = rows[start:start+height]
        cursor_row = sum(max(1,(len(s)+columns-1)//columns) for s in lines[:-1])+before//columns-start
        panes = self.panes()
        names = [[":"+name, self.surfaces[name][0] if name in self.surfaces else ""] for name in panes]
        meter = ""
        if self.display:
            def short(text):
                return text if len(text)<=10 else text[:9]+"…"
            d = self.display
            for j,name in enumerate(panes):
                if name not in self.surfaces:
                    continue
                i = d.names.index(name)
                if d.state(i) in ("active", "paused"):
                    ms = d.remaining[i]*1000/d.hz
                    names[j][0] = f":{short(name)}  {short(d.sponsors[i])}  {ms:.3f} ms"
            meter = (f"display  {d.remaining[0]*1000/d.hz:.1f} ms" if d.state(0) == "active"
                     else "display  "+d.state(0))
        while len(names)<2:
            names.append(["Surface "+str(len(names)+1),""])
        active = self.visible[cursor_row][0] if 0 <= cursor_row < len(self.visible) else ""
        pos = before % columns
        state = dict(w=w,h=h,mode=self.mode,meter=meter,rows=self.visible,surfaces=names,save=save,
                     controls=self.funding.layout(self.split,h) if self.funding else [],
                     funding=bool(self.funding and self.funding.open),
                     needsDisplay=bool(self.display and self.display.state(0) in ("exhausted","unfunded")),
                     thumb=46+max(0,h-106)*start//max(1,total),
                     before=active[:pos], after=active[pos:], cursorRow=cursor_row)
        blob = json.dumps(state).encode()
        self.paper.stdin.write(struct.pack("<I", len(blob))+blob)
        for name in panes:
            if name in self.surfaces:
                self.paper.stdin.write(self.surfaces[name][1])
        self.paper.stdin.flush()
        pixels = self.paper.stdout.read(w*h*4)
        try:
            self.desk.present(pixels)
        except RuntimeError as err:
            if "outside" not in str(err) and "deleted" not in str(err):
                raise
            self.desk.resize()

    def surface(self):
        with self.listener.accept()[0] as link:
            link.settimeout(5)
            if self.display:
                with link.makefile("rb") as stream:
                    self.display.respond(link,stream,self.funding)
                    self.surfaces = self.display.views()
                return
            with link.makefile("rb") as stream:
                header = stream.readline(64)
                if not re.fullmatch(rb"[a-z][a-z0-9-]{0,39} (dusk|night|dawn)\n", header):
                    raise ValueError("bad surface delivery")
                name, theme = header.decode().split()
                frame = stream.read(W*H*4)
                if len(frame) != W*H*4:
                    raise EOFError("short surface")
                if name not in self.surfaces and len(self.surfaces)==2:
                    del self.surfaces[next(iter(self.surfaces))]
                self.surfaces[name] = (theme, frame)
                self.paint()
                link.sendall(b"\x06")

    def step(self, timeout=None):
        desk = self.desk
        d = self.display
        if d and d.due is not None:
            delay = max(0, d.due-time.monotonic())
            timeout = delay if timeout is None else min(timeout, delay)
        ready,_,_ = select.select([desk.sock,self.shell.stdout,self.listener],[],[],
                                  0 if desk.events else timeout)
        changed = False
        if self.listener in ready:
            self.surface()
            changed = bool(d)
        if d and d.due is not None and time.monotonic() >= d.due:
            d.tick()
            self.surfaces = d.views()
            changed = True
        if self.shell.stdout in ready:
            data = os.read(self.shell.stdout.fileno(), 65536)
            if not data:
                self.running = False
                return
            self.text = (self.text + self.decode.decode(data))[-65536:]
            changed = True
        if desk.sock in ready:
            desk.event(*Screen.reply(desk))
        while desk.events:
            fid, data = desk.events.popleft()
            if fid == 5:
                self.keyboard(data)
                changed = True
            elif self.mouse(data):
                changed = True
        if changed:
            self.paint()

    def wait_prompt(self, prompt=">> "):
        deadline = time.monotonic()+15
        while self.running and not self.text.endswith(prompt) and time.monotonic()<deadline:
            self.step(0.2)
        if not self.text.endswith(prompt):
            raise RuntimeError("Fennel did not prompt\n"+self.text[-1000:])

    def enter(self, line, prompt=">> "):
        self.replace(line)
        self.keyboard(b"r\r\0R\r\0")
        self.wait_prompt(prompt)


def demo(t, check):
    t.wait_prompt()
    t.enter("(cadet.painter)")
    t.enter("(cadet.surface :sky)")
    t.enter("(cadet.surface :harbor)")
    t.enter("(cadet.bind :artist :program :painter)")
    t.enter("(cadet.bind :artist :surface :sky)")
    t.enter("(cadet.draw :artist :dusk)")
    t.enter("(. (cadet.fork-actor :artist :other) :name)")
    t.enter("(cadet.bind :other :surface :harbor)")
    t.enter("(cadet.draw :other :night)")
    if set(t.surfaces) != {"sky","harbor"} or "error:" in t.text:
        raise RuntimeError(t.text[-2000:])
    if check:
        first = t.surfaces["sky"]
        t.enter("(+ 20", ".. ")
        t.enter("   22)")
        if not t.text.endswith("42\n>> "):
            raise RuntimeError(t.text[-500:])
        t.enter("(cadet.draw :other :dawn)")
        if first != t.surfaces["sky"] or t.surfaces["harbor"][0] != "dawn":
            raise RuntimeError("wrong surface changed")
        t.enter("(cadet.draw :other :night)")
        if t.surfaces["harbor"][1] == first[1] or t.surfaces["harbor"][0] != "night":
            raise RuntimeError("missing guest palette change")
        print("PASS Return, multiline input, two bound surfaces and isolated repaint")
    t.replace("(cadet.draw :artist :dawn)")
    t.paint(save=check)
    if check:
        verify_views(t)


def verify_views(t, expected=None):
    desk = t.desk
    if t.split == desk.w:
        raise RuntimeError("enlarge the window to show the surfaces")
    pitch = (desk.h-46)//max(2, len(t.panes()))
    scale = min(48, (pitch-(38 if len(t.panes())==3 else 30))//5)
    width, height = 8*scale, 5*scale
    left = t.split+(416-width)//2
    for i, name in enumerate(expected or t.surfaces):
        top = 76+i*pitch
        if name is None:
            # The empty pane has a caption in the middle, but solid corners.
            offset = 4*(top*desk.w+left)
            if desk.last[offset:offset+4] != bytes.fromhex("d6dfc9ff"):
                raise RuntimeError("the previous picture was not cleared")
            continue
        frame = t.surfaces[name][1]
        for y in range(height):
            offset = 4*((top+y)*desk.w+left)
            row = (y*H//height)*W*4
            pixels = frame[row:row+W*4]
            if width!=W:
                pixels = b"".join(pixels[x:x+4] for x in (4*(j*W//width) for j in range(width)))
            if desk.last[offset:offset+width*4] != pixels:
                raise RuntimeError("surface differs from guest row")
    t.desk.verify()


def desktop(t, check, program=None):
    t.wait_prompt()
    d = t.display
    # A saved desktop may have different routes, invalidated inputs or no
    # machine credit. Keep the console available for repairs and deposits.
    if not check:
        t.enter("(c.actors)")
        if not all(d.remaining[:3]) or d.names[1:3]!=[name for _,name in ROUTES]:
            t.enter("(c.display)")
            return
    def wait_for(test):
        end = time.monotonic()+8
        while t.running and not test() and time.monotonic()<end:
            t.step(0.2)
        if not test() or "error:" in t.text:
            raise RuntimeError(t.text[-1600:])
    if check:
        wait_for(lambda: set(t.surfaces)=={"watch","lab"})
        def measure(clock):
            # Average FPS alone hid a long pause at every grant boundary.
            first = d.sequences[2]
            last = first
            start = stamp = time.monotonic()
            gaps, cores = [], set()
            while t.running and time.monotonic()-start < 2:
                t.step(0.1)
                if d.sequences[2] > last:
                    now = time.monotonic()
                    gaps.append(now-stamp)
                    stamp = now
                    last = d.sequences[2]
                    cores.add(d.last_cpu[2])
            elapsed = time.monotonic()-start
            gaps.append(time.monotonic()-stamp)
            if len(cores) < 2 or 0 in cores:
                raise RuntimeError(f"simulation failed to advance across CPUs {cores}")
            print(f"Simulation through Drawterm (clock {clock}): {(last-first)/elapsed:.1f} frames/s,"
                  f" longest gap {1000*max(gaps):.1f} ms, CPUs {sorted(cores)}")
        measure("visible")
        t.enter("(. (c.display :simulation) :last-cpu)")
        if t.text.rsplit(">> ", 2)[-2].splitlines()[-1] not in {str(i) for i in range(1,d.cpus)}:
            raise RuntimeError("missing CPU in the Fennel view")
        t.enter("(c.hide :clock)")
        if d.names[1]:
            raise RuntimeError("clock was not hidden")
        left = d.remaining[1]
        measure("hidden")
        if left != d.remaining[1]:
            raise RuntimeError("hidden clock used CPU during animation")
        t.enter("(c.present :clock)")
        wait_for(lambda: set(t.surfaces)=={"watch","lab"})
        before = d.frames[1:3]
        wait_for(lambda: all(a!=b for a,b in zip(before,d.frames[1:])))
        t.enter("(cadet.bind :simulation :surface :watch)")
        t.enter("(pcall cadet.present :simulation)")
        if "surface already in use" not in t.text or d.names[2]!="lab":
            raise RuntimeError(f"unexpected route result {d.names}\n"+t.text[-1200:])
        t.enter("(cadet.hide :simulation)")
        if "lab" in t.surfaces:
            raise RuntimeError("surface still visible")
        t.enter("(cadet.bind :simulation :surface :lab)")
        t.enter("(cadet.present :simulation)")
        t.replace("(+ 40 1)")
        t.keyboard(b"r\x01\0" + "r\uf012\0".encode()*6 + b"r\x0b\0r2\0r)\0r\r\0")
        t.wait_prompt()
        if not t.text.endswith("42\n>> "):
            raise RuntimeError(t.text[-500:])
        print("PASS live guest, exclusive routes, withdrawal and Ctrl-K during animation")
    t.enter("(c.services :clock)")
    t.enter("(c.station :simulation)")
    if check:
        if "Downward acceleration per step" not in t.text[-420:]:
            raise RuntimeError("missing guest directory: "+t.text[-500:])
        t.enter("(c.ask :simulation :seconds)")
        if not t.text.endswith("nil\n>> "):
            raise RuntimeError("guessed service returned data: "+t.text[-200:])
        print("PASS Space Station and hidden guest service through the Fennel prompt")
    t.enter("(c.get :station :simulation)")
    if check:
        t.enter("(global provider (c.get :station :simulation))")
        t.enter("(= provider.generation (. (c.ask provider) :generation))")
        if not t.text.endswith("true\n>> "):
            raise RuntimeError("no live publication: "+t.text[-300:])
    if program:
        t.replace("(c.get :outputs :simulation)")
    else:
        t.replace("")
    t.paint(save=check)
    if check:
        if len(t.surfaces)!=2:
            raise RuntimeError("both views must be visible")
        verify_views(t)
        pid = d.pid
        t.enter("(c.fork :timepiece :zulu)")
        t.enter('(c.build :zulu "display/utc.adb")')
        t.enter("(c.surface :sky)")
        t.enter("(c.fork-actor :clock :utc)")
        t.enter("(c.bind :utc :program :zulu)")
        t.enter("(c.bind :utc :input :unix-time)")
        t.enter("(c.bind :utc :surface :sky)")
        t.enter("(. (c.start :utc) :status)")
        t.enter("(. (c.refuel :utc :time 50 :world) :status)")
        wait_for(lambda: set(t.surfaces)=={"watch","lab","sky"})
        before = d.sequences[1:]
        wait_for(lambda: all(a>b for a,b in zip(d.sequences[1:],before)))
        if d.pid!=pid or d.generation[1:3]!=[0,0] or d.frames[3][:4]!=bytes.fromhex("3b1f10ff"):
            raise RuntimeError("expected three live actors on the original guest")
        t.paint(save=True)
        verify_views(t, ("watch","lab","sky"))
        (BUILD/"three-surfaces.png").write_bytes((BUILD/"live.png").read_bytes())
        print("PASS local time, simulation and UTC advancing together in Drawterm, guest",pid)
        frame = d.sequences[2]
        t.enter("(c.deposit :uplink 400 :setup)")
        t.enter("(each [_ a (ipairs [:nic :ipv4 :udp :application])] (c.refuel a :uplink 100 a))")
        def exchange(command, expected, binary=False):
            deadline = time.monotonic()+3
            while True:
                form = command
                if binary:
                    form = f"(let [r {command}] (if (= :table (type r)) r (= r body1472)))"
                t.enter(form)
                if t.text.endswith(expected+"\n>> "):
                    return
                if ':status "pending"' not in t.text.rsplit(">> ", 2)[-2] or time.monotonic()>=deadline:
                    raise RuntimeError("guest UDP reply missing: "+t.text[-450:])
                command = "(c.udp)"
                t.step(0.03)

        if d.peer:
            t.enter("(. (c.network) :peer)")
            if d.peer.boot not in t.text[-280:] or d.peer.boot==d.boot:
                raise RuntimeError("missing independent Station boot")
        exchange('(c.udp 7001 "Hello from Drawterm!")', '"HELLO FROM DRAWTERM!"')
        t.enter("(let [n (c.network) d (c.display)] (and (= n.boot d.boot) (= n.pid d.pid) (= n.sent n.frames 1)))")
        if not t.text.endswith("true\n>> ") or d.pid != pid:
            raise RuntimeError("network and display sessions differ: "+t.text[-450:])
        wait_for(lambda: d.sequences[2] > frame)
        t.paint(save=True)
        verify_views(t, ("watch","lab","sky"))
        capture = "udp-lan.png" if d.peer else "udp-desktop.png"
        if d.peer and d.peer.resident:
            capture = "udp-station.png"
        (BUILD/capture).write_bytes((BUILD/"live.png").read_bytes())
        if d.peer:
            d.peer.verify(1)
            exchange('(c.udp 7001 "another request")', '"ANOTHER REQUEST"')
            exchange('(c.udp 7000 "")', '""')
            t.enter('(global body1472 (string.rep (string.char 0 255 10 42) 368))')
            exchange('(c.udp 7000 body1472)', "true", binary=True)
            d.peer.verify(4)
            if d.peer.resident:
                t.enter("(c.info :shared)")
                t.enter("(c.fork :shared :draft)")
                t.enter("(c.put :draft :rate 7)")
                t.enter("(c.diff :draft)")
                if ':status "ready"' not in t.text.rsplit(">> ", 2)[-2]:
                    raise RuntimeError("Station fork preview failed: "+t.text[-450:])
                t.paint(save=True)
                (BUILD/"shared.png").write_bytes((BUILD/"live.png").read_bytes())
                print("PASS Station mount and local fork preview in Drawterm")
        print("PASS Drawterm UDP on the same boot as three live surfaces",d.boot,pid)
        # Exercise the documented edit with no host filename. An active
        # actor keeps its installed image until the owner replaces it.
        mark = 4*(10*W+170)
        before = d.sequences[1:3]
        t.enter("(global body (c.text :zulu :source))")
        t.enter('(global edited (string.gsub body "91DDFF" "FFB650"))')
        t.enter("(c.text :zulu :source edited)")
        t.enter("(c.build :zulu)")
        t.enter("(= (c.get :gnat :result) (c.get :zulu :elf-aarch64))")
        if not t.text.endswith("true\n>> ") or d.frames[3][mark:mark+4]!=bytes.fromhex("ffdd91ff"):
            raise RuntimeError("the edit did not leave the old image running: "+t.text[-600:])
        t.enter("(c.kill :utc)")
        t.enter("(c.start :utc)")
        t.enter("(c.refuel :utc :time 50 :amber)")
        wait_for(lambda: d.frames[3] and all(a>b for a,b in zip(d.sequences[1:3],before)))
        if d.frames[3][mark:mark+4]!=bytes.fromhex("50b6ffff") or d.generation[1:3]!=[0,0]:
            raise RuntimeError("new UTC lettering or original actors missing")
        verify_views(t, ("watch","lab","sky"))
        print("PASS hosted source edit, pathless build and new UTC pixels alongside both original actors")
        t.enter("(c.kill :utc)")
        verify_views(t, ("watch","lab"))
        t.enter("(global old (cadet.display :simulation))")
        t.enter("(cadet.kill old)")
        if '"retired"' not in t.text[-40:] or "lab" in t.surfaces:
            raise RuntimeError("simulation did not retire: "+t.text[-200:])
        before = d.sequences[1]
        wait_for(lambda: d.sequences[1]>before)
        t.enter("(. (cadet.balance :physics) :held)")
        if not t.text.endswith("0\n>> "):
            raise RuntimeError(t.text[-200:])
        print("PASS Fennel kill, physics credit settled, clock and shell remain live")
        t.enter("(c.bind :clock :surface :lab)")
        t.enter("(c.present :clock)")
        if set(t.surfaces) != {"lab"} or t.surfaces["lab"][1] != d.frames[1]:
            raise RuntimeError("clock missed :lab")
        verify_views(t, (None, "lab"))
        t.enter("(c.bind :clock :surface :watch)")
        t.enter("(c.present :clock)")
        verify_views(t, ("watch", None))
        print("PASS clock moved to the lower pane and back, previous pane cleared")
        t.enter("(cadet.surface :bench)")
        t.enter("(cadet.bind :simulation :surface :bench)")
        t.enter("(. (cadet.restart :simulation) :status)")
        t.enter("(cadet.kill old)")
        if '"stale"' not in t.text[-40:] or d.state(2) != "unfunded":
            raise RuntimeError(t.text[-500:])
        t.enter("(. (cadet.compact-ledger :physics 1) :status)")
        if '"compacted"' not in t.text[-40:]:
            raise RuntimeError(t.text[-500:])
        t.enter("(global grant (cadet.reserve :physics 30 :first))")
        t.enter("(. (cadet.give :simulation grant) :status)")
        t.enter("(. (cadet.refuel :simulation :physics 20 :first 1) :status)")
        if '"stale"' not in t.text[-40:]:
            raise RuntimeError(t.text[-500:])
        wait_for(lambda: "bench" in t.surfaces and d.sequences[2]>0)
        if "lab" in t.surfaces or d.generation[2]!=1 or d.pid!=pid:
            raise RuntimeError("bad restart")
        t.enter("(select 2 (c.ask provider))")
        if not t.text.endswith('"stale"\n>> '):
            raise RuntimeError("old publication addressed replacement: "+t.text[-240:])
        t.enter("(. (c.get :outputs :simulation) :generation)")
        if not t.text.endswith("2\n>> "):
            raise RuntimeError("no new publication: "+t.text[-240:])
        print(f"PASS new surface, stale service, kill and grant refused, same {d.cpus}-CPU guest")
        t.enter("(c.kill :simulation)")
        t.enter("(c.fork-actor :clock :clock2)")
        t.enter("(c.bind :clock2 :surface :lab)")
        t.enter("(c.start :clock2)")
        if d.state(2)!="unfunded" or d.actors[2]!="clock2" or "lab" in t.surfaces:
            raise RuntimeError("fork inherited a picture or grant: "+t.text[-500:])
        t.enter("(c.refuel :clock2 :time 50 :second)")
        wait_for(lambda: "lab" in t.surfaces and d.frames[1]==d.frames[2])
        verify_views(t, ("watch","lab"))
        before = d.sequences[1:3]
        wait_for(lambda: all(a>b for a,b in zip(d.sequences[1:],before)))
        if d.pid!=pid or d.generation[1]!=0:
            raise RuntimeError("fork replaced the original clock")
        print("PASS two independently funded clocks, identical time pixels, both ticking in one guest")
        local_frame = d.sequences[1]
        t.enter("(c.build :zulu)")
        t.enter("(c.kill :clock2)")
        t.enter("(c.bind :utc :surface :lab)")
        t.enter("(c.start :utc)")
        t.enter("(c.refuel :utc :time 50 :return)")
        wait_for(lambda: d.sequences[1]>local_frame and d.sequences[3]>=2)
        if (d.pid!=pid or d.generation[1]!=0 or d.actors[3]!="utc" or
                d.frames[3][0:4]!=bytes.fromhex("3b1f10ff") or d.frames[1]==d.frames[3]):
            raise RuntimeError("expected local and UTC faces in the original guest")
        verify_views(t, ("watch","lab"))
        print("PASS hot-loaded UTC clock next to the original local clock, guest", pid)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    options = parser.add_mutually_exclusive_group()
    for mode in ("demo","check","live","check-live"):
        options.add_argument("--"+mode, action="store_true")
    parser.add_argument("--desk", metavar="NAME", help="use a separate saved live desktop")
    parser.add_argument("--fresh", action="store_true",
                         help="use a disposable collection, including with --live")
    parser.add_argument("--program", type=Path, metavar="FILE.adb",
                         help="preview a SPARK drawing program in a disposable desktop")
    parser.add_argument("--cpus", type=int, metavar="N", help="4..36 vCPUs for native guests (default CADET_CPUS or 4)")
    target = parser.add_mutually_exclusive_group()
    target.add_argument("--peer", metavar="HOST", help="start a temporary Keel Station over SSH")
    target.add_argument("--station", metavar="HOST", help="attach to an already running Keel Station")
    parser.add_argument("--peer-cpus", type=int, metavar="N", help="4..36 vCPUs on the other Station")
    parser.add_argument("--portable", action="store_true", help="include temporary Homebrew QEMU on the receiving Mac")
    args = parser.parse_args()
    host = args.station if args.station is not None else args.peer
    if host is not None:
        if not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9_.@-]{0,252}", host):
            parser.error("expected an SSH hostname or user@host")
        if not (args.live or args.check_live or args.program):
            parser.error("choose --live, --check-live or --program for networking")
    if args.peer is not None:
        if args.peer_cpus is None:
            args.peer_cpus = int(os.getenv("CADET_PEER_CPUS", os.getenv("CADET_CPUS", "4")))
        if not 4 <= args.peer_cpus <= 36:
            parser.error("choose 4..36 peer CPUs")
    elif args.peer_cpus is not None or args.portable:
        parser.error("--peer-cpus and --portable require --peer")
    if args.program and (args.demo or args.check):
        parser.error("--program runs on the live desktop")
    if args.cpus is not None:
        if not 4 <= args.cpus <= 36:
            parser.error("choose 4..36 CPUs")
        os.environ["CADET_CPUS"] = str(args.cpus)
    os.chdir(HERE.parent)
    live = args.live or args.check_live or args.program is not None
    saved = not (args.demo or args.check or args.fresh or args.check_live or args.program)
    root = Path(".cadet-live" if live else ".cadet") if saved else None
    if args.desk is not None:
        if not args.live or not saved or not re.fullmatch("[a-z][a-z0-9-]{0,39}",args.desk):
            parser.error("--desk needs --live, a lowercase name and a saved collection")
        root = Path(".cadet-desktops")/args.desk
    if root is not None and os.getenv("CADET_BUNDLE") == "1":
        root = Path(os.environ["CADET_DATA_HOME"]) / root
    opened = False
    try:
        with session(root, live, args.program, args.check_live, host, args.peer_cpus,
                     args.portable, resident=bool(args.station)) as t:
            opened = True
            if args.demo or args.check:
                demo(t,args.check)
            if live:
                desktop(t,args.check_live,args.program)
            while t.running and not (args.check or args.check_live):
                t.step()
    except (EOFError, BrokenPipeError, ConnectionResetError):
        if args.check or args.check_live or not opened:
            raise


@contextlib.contextmanager
def session(root, live, program=None, check=False, host=None, peer_cpus=None, portable=False, *, resident=False):
    with contextlib.ExitStack() as stack:
        tmp = Path(stack.enter_context(tempfile.TemporaryDirectory(prefix="cadet-",dir="/tmp")))
        listener = stack.enter_context(socket.socket(socket.AF_UNIX))
        endpoint = str(tmp/"display")
        listener.bind(endpoint)
        listener.listen(1)
        collection = root if root is not None else tmp/"collection"
        collection.mkdir(mode=0o700,parents=True,exist_ok=True)
        if root is not None and live:
            # Keep the window exclusive until the guest has returned its
            # final receipts, even after the Fennel writer has exited.
            lock = stack.enter_context((collection/".desktop").open("a"))
            try:
                fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            except BlockingIOError:
                raise SystemExit("Live desktop already open. Use --live --fresh for a temporary window.")
        env = dict(os.environ, TERM="dumb")
        display = None
        if live:
            mode = os.getenv("CADET_ACCEL", "hvf")
            peer = None
            if host:
                from station import station
                peer = stack.enter_context(station(host, mode, peer_cpus, portable, resident=resident))
            display = stack.enter_context(guest(collection/"sponsors.sqlite",mode, program=program, peer=peer,
                                               automatic=150 if program else 20 if check else 50))
            if resident:
                env["CADET_SHARED"] = "1"
            env["CADET_LIVE"] = endpoint
            env["CADET_IMAGES"] = str(display.images)
            env["CADET_DESKTOP_PHYSICS_MS"] = str(150 if program else 20 if check else 50)
        else:
            env["CADET_DISPLAY"] = endpoint
        desk = stack.enter_context(window(drawterm(), Desk))
        paper = subprocess.Popen([BUILD/"paper"],stdin=subprocess.PIPE,stdout=subprocess.PIPE)
        shell = subprocess.Popen(["build/spaces/cadet", collection], env=env,
                                 stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        try:
            t = Terminal(desk,shell,paper,listener,"saved" if root is not None else "temporary",display)
            t.paint()
            yield t
        finally:
            for proc in (shell,paper):
                proc.stdin.close()
                try:
                    proc.wait(timeout=3)
                except subprocess.TimeoutExpired:
                    proc.terminate()
                    proc.wait(timeout=3)


if __name__ == "__main__":
    main()
