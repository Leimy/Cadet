"""One private control socket to a desktop with a native guest ledger."""
from volume import volume
from boot import provision
from contextlib import contextmanager
from math import isqrt
import os
import re
import socket
import struct
import subprocess
import tempfile
import time
from pathlib import Path

ACTORS = ("display", "clock", "simulation")
NETWORK = ("nic", "ipv4", "udp", "application")
NET_GRANT = struct.Struct("<3Q41s")
CHANNELS = (1, 2, 3)
CONTROL = 8
STATUS = ("ok", "funded", "unfunded", "active", "duplicate", "conflict", "retired", "restarted",
          "stale", "busy", "reserved", "returned", "consumed", "compacted", "full", "rejected")
FRAME_ONLY, LOCAL, GRAVITY, UNIX = range(4)
INPUTS = ("none", "local-time", "gravity", "unix-time")
CHOICE = struct.Struct("<QQ48s48s16s")
LAUNCH_ERRORS = {3:"invalid launch", 4:"storage unavailable", 5:"unknown actor",
                 6:"bind a drawing surface first", 7:"surface already in use",
                 8:"bind input to local-time, unix-time or gravity",
                 9:"requested architecture does not match guest aarch64",
                 10:"source changed. Rebuild the program before starting",
                 11:"missing elf-aarch64", 12:"check program and environment bindings"}
DIRECT, RESERVE, GIVE, SURRENDER, COMPACT, INSPECT = range(6)
COMMAND = struct.Struct("<QQ41s41s6x5Q")
REPORT = struct.Struct("<13Q40s")
VIEW = struct.Struct("<73Q")
FRAMES_SIZE = VIEW.size*len(CHANNELS)
# Frame mask, last completed turn per actor, protocol version and magic.
UPDATE = struct.Struct("<B4B3s")
UPDATE_SIZES = tuple(UPDATE.size + n*VIEW.size for n in range(len(CHANNELS)+1))
INSPECT_REQUEST = struct.Struct("<3Q")
INSPECT_HEADER = struct.Struct("<2Q")
BINDING = struct.Struct("<8s8sQ32s")
INSPECT_SIZE = INSPECT_HEADER.size + 2*BINDING.size
SPACES = {"station": 4, "outputs": 5}
SNAPSHOT = struct.Struct("<7Q")
EVENT = struct.Struct("<4Q8s8sQ32s")
HISTORY = 10
SPACE_SIZE = SNAPSHOT.size + (len(CHANNELS)+HISTORY)*EVENT.size


def sample(seconds=None, epoch=None):
    # Both time sources describe the same instant, including at midnight.
    # Bits 0..19 carry local seconds and the three frame request flags.
    epoch = int(time.time()) if epoch is None else epoch
    if seconds is None:
        now = time.localtime(epoch)
        seconds = now.tm_hour*3600 + now.tm_min*60 + min(now.tm_sec, 59)
    if not (0 <= seconds < 86400 and 0 <= epoch < 1 << 44):
        raise ValueError("invalid clock sample")
    return epoch << 20 | seconds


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
def guest(ledger, mode="hvf", cpus=None, program=None, peer=None, automatic=0):
    if cpus is None:
        cpus = int(os.getenv("CADET_CPUS", "4"))
    if not 4 <= cpus <= 36:
        raise ValueError("choose 4..36 CPUs")
    host, child = socket.socketpair()
    with host, child, volume(ledger) as disk, volume(ledger,collection=True) as collection, tempfile.TemporaryDirectory() as build:
        command = ["build/storage/store", "display", disk, mode, str(cpus)]
        directory = Path(build)
        if program:
            body = Path(program).resolve()
            if body.suffix!=".adb" or not 1<=body.stat().st_size<=65536:
                raise ValueError("expected a 1..65536 byte Ada .adb")
            unit = body.stem
            spec = body.with_suffix(".ads")
            if spec.is_file():
                if not 1<=spec.stat().st_size<=65536:
                    raise ValueError("expected a 1..65536 byte Ada .ads")
                (directory/"2.ads").write_bytes(spec.read_bytes())
            (directory/"2.unit").write_text(unit)
            (directory/"2.adb").write_bytes(body.read_bytes())
            args = ["./display/live-build.sh", "--space", unit, directory, directory/"2.adb"]
            if (directory/"2.ads").exists():
                args.append(directory/"2.ads")
            subprocess.run(args, check=True)
        provision(collection, directory if program else None)
        env = os.environ.copy()
        env["CADET_BOOT_MS"] = str(automatic)
        env["CADET_COLLECTION_DISK"] = str(collection)
        env.pop("CADET_DESKTOP_FD", None)
        descriptors = ()
        if peer:
            fd = peer.endpoint.fileno()
            env["CADET_DESKTOP_FD"] = str(fd)
            descriptors = (fd,)
        worker = subprocess.Popen(command, stdin=child, env=env, pass_fds=descriptors)
        if peer:
            peer.endpoint.close()
        child.close()
        host.settimeout(10)
        try:
            yield Display(host, cpus, directory, peer, automatic)
        finally:
            host.close()  # EOF retires all actors and settles the SQLite holds.
            if worker.wait(timeout=12):
                raise RuntimeError("display shutdown failed, check sponsor balances")


class Display:
    def __init__(self, link, requested, directory, peer=None, automatic=0):
        self.link, self.peer = link, peer
        magic, self.hz, self.pid, self.cpus = struct.unpack("<4Q", read(link, 32))
        expected = 0x434144455416 if peer else 0x434144455415
        if magic != expected or not self.hz or self.cpus != requested:
            raise ValueError("unexpected display guest, rebuild with ./storage/host.sh")
        self.boot_id, = struct.unpack("<Q", read(link, 8))
        self.images = directory  # empty compiler workspace on ordinary boots
        startup = struct.Struct("<QQ48s48s16s48sQQ")
        self.startup = []
        self.boot_messages = []
        for i in range(4):
            reason, profile, program, surface, image, actor, ticks, attempt = startup.unpack(read(link,startup.size))
            if profile>3 or reason>13 or bool(ticks)!=bool(attempt):
                raise ValueError("invalid guest boot descriptor")
            self.startup.append((reason,profile,*(s.rstrip(b"\0").decode() for s in
                                 (program,surface,image,actor)),ticks,attempt))
        self.inputs = [FRAME_ONLY, LOCAL, GRAVITY, FRAME_ONLY]
        self.actors = list(ACTORS)+[None]
        # Guest Space events are keyed by (channel, generation). Decode
        # old events with their original names, even after a replacement.
        self.automatic = bool(automatic)
        self.boot = f"b{self.boot_id:024x}"
        self.retired = {3}
        self.generation = [0]*4
        self.sponsors = ["-"]*4
        self.remaining = [0]*4
        self.names = [None]*4
        self.sequences = [0]*4
        self.last_cpu = [0]*4
        self.frames = [None]*4
        self.blocked = False
        self.due = None
        self.query_number = 0
        self.answer = None
        for i,(reason,profile,program,surface,image,actor,ticks,attempt) in enumerate(self.startup):
            if reason:
                self.retired.add(i)
                if reason!=1:
                    field = ("display","clock","simulation","extra")[i]
                    message = f"Startup :{field} paused. {LAUNCH_ERRORS.get(reason,'Invalid program')}"
                    self.boot_messages.append(message)
                    print(message)
                continue
            self.retired.discard(i)
            self.actors[i] = actor
            self.inputs[i] = profile
            if i and automatic:
                self.names[i] = surface
            if attempt:
                self.sponsors[i] = ("desktop","time","physics","time")[i]
        self.owners = [[name] for name in self.actors]
        self.ports = {name:i for i,name in enumerate(self.actors) if name}
        if automatic:
            self.exchange(CONTROL)
            self.due = time.monotonic()

    def exchange(self, slot, value=0, sponsor="", ref="", generations=None, op=DIRECT, epoch=1, query=b""):
        target = self.generation[1:] if generations is None else generations
        if len(query) != (INSPECT_REQUEST.size if slot == 7 else 0):
            raise ValueError("invalid inspection request")
        payload = (struct.pack("<48s48s48s", *((name or "").encode() for name in self.names[1:]))
                   if slot == 6 else query)
        self.link.sendall(COMMAND.pack(slot, value, sponsor.encode(), ref.encode(), *target, op, epoch) + payload)
        self.answer = None
        status, attempt, blocked, *left, serial, size, third_left, first, second, third, self.epoch, ticket = REPORT.unpack(
            read(self.link, REPORT.size))
        if slot == 6:
            reason, profile, *fields = CHOICE.unpack(read(self.link, CHOICE.size))
            self.selection = (reason, profile, *(s.rstrip(b"\0").decode() for s in fields))
        self.ticket = ticket.rstrip(b"\0").decode() or "-"
        left.append(third_left)
        actual = [0, first, second, third]
        expected = self.generation.copy()
        if status == 7:
            expected[value] += 1
        if actual != expected:
            raise ValueError("unexpected display generation")
        self.generation = actual
        self.blocked = bool(blocked & 1)
        for i in CHANNELS:
            if blocked & (1 << i):
                self.retired.add(i)
                self.last_cpu[i] = 0
                self.names[i] = self.frames[i] = None
        if not self.blocked:
            self.remaining = left
        if status == 1:
            self.sponsors[slot] = sponsor
        self.sequences[0] = serial
        if size == SPACE_SIZE:
            self.answer = read(self.link, size)
        elif size:
            if size in UPDATE_SIZES:
                header = read(self.link, UPDATE.size)
                mask, *cores, version = UPDATE.unpack(header)
                slots = [i for i in CHANNELS if mask & (1 << (i-1))]
                if (version != b"\x01DC" or mask >= 8 or size != UPDATE_SIZES[len(slots)]
                        or any(core >= self.cpus for core in cores)):
                    raise ValueError("invalid desktop update")
                self.last_cpu = cores
                payload = read(self.link, size-UPDATE.size)
            else:
                # Full replies carry inspection results and support older guests.
                if size not in (FRAMES_SIZE, FRAMES_SIZE+INSPECT_SIZE):
                    raise ValueError("wrong frame length")
                slots = CHANNELS
                payload = read(self.link, FRAMES_SIZE)
                if size > FRAMES_SIZE:
                    self.answer = read(self.link, INSPECT_SIZE)
            for i, (seq, *words) in zip(slots, VIEW.iter_unpack(payload)):
                if i in self.retired or seq >> 32 != self.generation[i]:
                    continue  # retirement clears the guest view to sequence zero
                seq &= 0xffffffff
                if seq < self.sequences[i]:
                    raise ValueError("old surface")
                if seq > self.sequences[i]:
                    self.frames[i] = raster(words)
                    self.sequences[i] = seq
        return STATUS[status], attempt

    def tick(self, seconds=None, epoch=None):
        started = time.monotonic()
        mask = sum(1 << (i-1) for i in CHANNELS if self.names[i])
        running = any(self.names[i] and self.remaining[i] for i in CHANNELS)
        self.exchange(4, sample(seconds,epoch) + mask*86400)
        if self.blocked:
            self.due = time.monotonic()+0.2
        elif not self.remaining[0] or not running:
            self.due = None
        else:
            # One extra turn collects the last acknowledged ticket after expiry.
            fast = any(self.names[i] and self.remaining[i] and self.inputs[i] in (FRAME_ONLY,GRAVITY)
                       for i in CHANNELS)
            # Count guest + presentation work toward the frame period.
            # A late frame never creates a backlog of missed ticks.
            self.due = started + (1/60 if fast else 0.5)

    def inspect(self, slot, name=None):
        # Only relay the guest's answer. No service names or access rules
        # are known here. Zero enumerates and long names cannot alias a key.
        key = 0 if name is None else int.from_bytes(name.encode("ascii"), "little")
        if key >= 1 << 64:
            key = (1 << 64)-1
        self.query_number += 1
        if self.query_number >= 1 << 32:
            return "busy"
        token = self.generation[slot] << 32 | self.query_number
        query = INSPECT_REQUEST.pack(slot, token, key)
        if slot in self.retired:
            return "retired"
        if self.blocked:
            self.exchange(CONTROL)
        start = time.monotonic()
        while time.monotonic()-start < 1:
            if self.blocked:
                return "waiting"
            for i in (0, slot):
                if not self.remaining[i]:
                    return "refuel "+self.actors[i]
            self.exchange(7, sample(), query=query)
            if self.answer and INSPECT_HEADER.unpack_from(self.answer) == (slot, token):
                rows = ["ok"]
                for label, unit, value, purpose in BINDING.iter_unpack(self.answer[INSPECT_HEADER.size:]):
                    label, unit, purpose = (s.rstrip(b"\0") for s in (label, unit, purpose))
                    if not label:
                        continue
                    # A broken drawing program must not break the owner console.
                    if (not re.fullmatch(rb"[a-z][a-z0-9-]{0,7}", label)
                            or not re.fullmatch(rb"[a-z0-9/]{1,8}", unit)
                            or not re.fullmatch(rb"[ -~]+", purpose)):
                        return "invalid"
                    rows.append(f"{label.decode()} {unit.decode()} {value} {purpose.decode()}")
                return "\n".join(rows)
            time.sleep(0.001)
        return "busy"

    def space(self, name):
        # Each response contains an entire guest cut and its event suffix.
        # Never reconstruct a missing answer from display status or the ELF.
        channel = SPACES[name]
        self.query_number += 1
        request = self.query_number
        if request >= 1 << 32:
            return "busy"
        query = INSPECT_REQUEST.pack(channel, request, 0)
        if self.blocked:
            self.exchange(CONTROL)
        start = time.monotonic()
        while time.monotonic()-start < 1:
            if self.blocked:
                return "waiting"
            if not self.remaining[0]:
                return "refuel display"
            self.exchange(7, 0, query=query)
            if not self.answer or len(self.answer) != SPACE_SIZE:
                continue
            dest, token, cut, cursor, *life = SNAPSHOT.unpack_from(self.answer)
            if (dest, token) != (channel, request):
                continue
            if not cut <= cursor <= cut + HISTORY:
                return "invalid"
            owners = " ".join(f"{self.actors[i] or '-'} {stamp}" for i, stamp in zip(CHANNELS, life))
            rows = [f"ok {self.boot} {owners} {cut} {cursor}"]
            for index, event in enumerate(EVENT.iter_unpack(self.answer[SNAPSHOT.size:])):
                slot, kind, version, stamp, label, unit, value, purpose = event
                if not kind:
                    continue
                if slot not in CHANNELS or kind > 3 or not version or version > cursor:
                    return "invalid"
                if index < len(CHANNELS):
                    if version > cut or kind == 3:
                        continue
                    action = "snapshot"
                else:
                    if version != cut + index + 1 - len(CHANNELS):
                        return "invalid"
                    action = ("", "Create", "Change", "Delete")[kind]
                generation, seq = (stamp >> 32)+1, stamp & 0xffffffff
                if generation > len(self.owners[slot]) or not self.owners[slot][generation-1]:
                    return "invalid"
                row = f"{self.owners[slot][generation-1]} {action} {version} {generation} {seq}"
                if kind != 3:
                    label, unit, purpose = (s.rstrip(b"\0") for s in (label, unit, purpose))
                    if (not re.fullmatch(rb"[a-z][a-z0-9-]{0,7}", label)
                            or not re.fullmatch(rb"[a-z0-9/]{1,8}", unit)
                            or not re.fullmatch(rb"[ -~]+", purpose)):
                        return "invalid"
                    row += f" {label.decode()} {unit.decode()} {value} {purpose.decode()}"
                rows.append(row)
            return "\n".join(rows)
        return "busy"

    def install(self, slot, actor, fresh, surface=None):
        if slot not in self.retired:
            return "active" if self.actors[slot] == actor else "full", 0
        if surface and surface in self.names:
            return "occupied", 0
        status, attempt = self.exchange(6, slot, actor, "1" if fresh else "0")
        reason, source, _, resolved, _ = self.selection
        if reason:
            return "launch-error " + LAUNCH_ERRORS.get(reason,"invalid program"), 0
        if status == "restarted":
            surface = surface or resolved
            self.retired.remove(slot)
            self.sequences[slot] = 0
            self.last_cpu[slot] = 0
            self.frames[slot] = None
            self.names[slot] = surface
            self.sponsors[slot] = "-"
            self.actors[slot] = actor
            self.ports[actor] = slot
            self.owners[slot].append(actor)
            self.inputs[slot] = source
        return status, attempt

    def network(self, slot=9, value=0, sponsor="", ref="", op=DIRECT, epoch=1, payload=b""):
        self.link.sendall(COMMAND.pack(slot, value, sponsor.encode(), ref.encode(),
                                       *self.generation[1:], op, epoch) + payload)
        (state, attempt, self.epoch, boot, pending, frames, received, interrupts,
         answered, size, cutoffs, resumes) = struct.unpack("<12Q", read(self.link, 96))
        if self.peer:
            # The host test peer isn't installed. Count observed outbound
            # frames, never infer a send from accepting a console command.
            answered = self.peer.relay.tx[0]
        if boot != self.boot_id or frames > answered or answered > frames + 1:
            raise ValueError("inconsistent network session")
        turns = struct.unpack(f"<{self.cpus}Q", read(self.link, 8*self.cpus))
        rows = [f"{self.boot} {self.pid} {self.cpus} {self.hz} {pending} {frames} {received} "
                f"{interrupts} {answered} {cutoffs} {resumes}", " ".join(map(str, turns))]
        blocked = None
        for actor in NETWORK:
            left, grant, ticks, payer = NET_GRANT.unpack(read(self.link, NET_GRANT.size))
            payer = payer.rstrip(b"\0").decode() or "-"
            status = "active" if left else "exhausted" if grant else "unfunded"
            if not left and not blocked:
                blocked = f"{status} {actor} {grant}"
            rows.append(f"{actor} {status} {payer} {grant} {ticks} {left}")
        if slot == 9:
            if self.peer:
                p = self.peer
                rows.append(f"peer {p.host} {p.boot} {p.cpus} {int(p.relay.failure is not None)} {int(p.resident)}")
            return "\n".join(rows)
        if slot < 14:
            return self.report(STATUS[state], attempt)
        if self.peer and size == (1 << 64)-3 and slot == 14 and pending:
            return f"submitted {frames+1}"
        if size == (1 << 64)-2:
            return "none"
        if size == (1 << 64)-1:
            return f"blocked {pending} {blocked or 'pending - 0'}"
        if size > 1472:
            raise ValueError("invalid UDP length")
        return "data " + read(self.link, size).hex()

    def respond(self, link, stream, funding=None):
        header = stream.readline(256)
        if header.startswith(b"volume "):
            if not re.fullmatch(rb"volume [0-9]{2,4}\n",header):
                raise ValueError("invalid volume request")
            n=int(header.split()[1])
            if not 80<=n<=4048:
                raise ValueError("invalid volume fragment")
            packet=stream.read(n)
            if len(packet)==n:
                link.sendall(self.collection(packet))
            return
        reply = self.request(stream, funding, header)
        if self.peer and reply.startswith("submitted "):
            self.peer.notify(link.dup(), int(reply.split()[1]))
        else:
            link.sendall((reply+"\n").encode())

    def request(self, stream, funding=None, header=None):
        line = (header if header is not None else stream.readline(256)).decode("ascii")
        if funding and line.startswith("funding "):
            funding.reply(line[8:].strip())
            return "ok"
        if line.startswith("book "):
            parts=line.split()
            if len(parts)!=8:
                return "invalid"
            _,op,payer,ms,ref,epoch,actor,target=parts
            if not (op in ("6","7","8","9","10","11","14") and
                    all(re.fullmatch("[a-z][a-z0-9-]{0,39}",s) for s in (payer,actor)) and
                    (ref=="-" or re.fullmatch("[a-z][a-z0-9-]{0,39}",ref)) and
                    ms.isdigit() and int(ms)<=1000000000 and epoch.isdigit() and
                    0<int(epoch)<2**63 and target in ("0","1","2","3","4","5","6")):
                return "invalid"
            return self.book(int(op),payer,int(ms),"" if ref=="-" else ref,int(epoch),actor,int(target))
        if line == "startup\n":
            return "\n".join(self.boot_messages)
        if line == "network\n":
            return self.network()
        if line == "collect-udp\n":
            return self.network(15)
        send = re.fullmatch(r"udp (700[012]) ([0-9]{1,4})\n", line)
        if send:
            length = int(send[2])
            if length > 1472 or (send[1]=='7002' and not (self.peer and self.peer.resident)):
                return "invalid"
            data = stream.read(length)
            if len(data) != length:
                return "invalid"
            return self.network(14, length + ((int(send[1])-7000) << 16), payload=data)
        return self.control(line)

    def collection(self, packet):
        self.link.sendall(COMMAND.pack(17,len(packet),b"",b"",0,0,0,0,0)+packet)
        reply=read(self.link,24)
        size=struct.unpack_from("<Q",reply,16)[0]
        if size>3968:
            raise ValueError("invalid collection response")
        return reply+read(self.link,size)

    def book(self, op, sponsor="user", ms=0, ref="", epoch=1, actor="user", target=0):
        self.link.sendall(COMMAND.pack(16,ms,sponsor.encode(),ref.encode(),target,0,0,op,epoch)
                          + struct.pack("41s",actor.encode()))
        return read(self.link,320).split(b"\0",1)[0].decode().strip()

    def control(self, text):
        parts = text.split()
        if not all(re.fullmatch("[a-z][a-z0-9-]{0,39}", p) or
                   re.fullmatch("[0-9]{1,3}", p) for p in parts):
            return "invalid"
        if len(parts) == 2 and parts[0] == "space" and parts[1] in SPACES:
            return self.space(parts[1])
        if len(parts) in (2, 3) and parts[0] == "inspect" and parts[1] in self.actors[1:]:
            return self.inspect(self.ports[parts[1]], *parts[2:])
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
            status, attempt = self.exchange(CONTROL, sponsor=parts[1], op=op, epoch=epoch)
        elif (len(parts) == 4 and parts[0] in ("reserve", "surrender") and
              parts[2].isdigit() and 1 <= int(parts[2]) <= 250):
            op = RESERVE if parts[0] == "reserve" else SURRENDER
            status, attempt = self.exchange(CONTROL, int(parts[2]), parts[1], parts[3], op=op, epoch=epoch)
        elif parts == ["status"]:
            status, attempt = self.exchange(CONTROL)
        elif len(parts)==2 and parts[0]=="start":
            actor = parts[1]
            if actor in NETWORK or actor in ("display","user","sqlite") or actor.isdigit():
                return "invalid"
            # A name keeps its channel for this boot, so generation numbers
            # for that name can never collide with a saved receipt.
            slot = self.ports.get(actor, min(self.retired, default=None))
            if slot is None:
                return self.report("full", 0)
            status, attempt = self.install(slot, actor, True)
            if status.startswith("launch-error "):
                return status
            self.due = time.monotonic()
            if status == "restarted":
                _, profile, program, _, image = self.selection
                return self.report(status, attempt) + f"\nloaded {program} {image} {INPUTS[profile]}"
        elif (len(parts) in (5,7) and parts[0] in ("grant","give") and parts[1] in NETWORK
              and parts[3].isdigit() and 1 <= int(parts[3]) <= 250):
            if len(parts)==7 and parts[5:] != [self.boot,"g1"]:
                return self.report("stale", 0)
            return self.network(10+NETWORK.index(parts[1]), int(parts[3]), parts[2], parts[4],
                                DIRECT if parts[0]=="grant" else GIVE, epoch)
        elif len(parts) >= 2 and parts[1] in self.ports:
            slot = self.ports[parts[1]]
            if parts[1] != self.actors[slot]:
                return self.report("stale", 0)
            # A saved display record addresses one execution, even across
            # socket reconnects. A bare name deliberately follows the slot.
            # The headless renderer can place a client on a test surface.
            arity = {"grant": 5, "give": 5, "kill": 2, "hide": 2, "present": 3,
                     "restart": 3 if len(parts)==5 else 2}.get(parts[0])
            if arity and len(parts) == arity + 2:
                address, parts = parts[-2:], parts[:-2]
                if address != [self.boot, f"g{self.generation[slot]+1}"]:
                    return self.report("stale", 0)
            if parts[0] == "restart" and len(parts) in (2,3) and slot:
                if self.automatic and len(parts)!=2:
                    return "invalid"
                status, attempt = self.install(slot, parts[1], False, *parts[2:])
                if status == "occupied" or status.startswith("launch-error "):
                    return status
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
        for i, name in enumerate(self.actors):
            if name is None:
                continue
            state = self.state(i)
            us = self.remaining[i]*1000000//self.hz
            rows.append(f"{name} {state} {self.names[i] or '-'} {self.sponsors[i]} {us} {self.sequences[i]} {self.generation[i]+1} {self.last_cpu[i]}")
        return "\n".join(rows)

    def state(self, slot):
        if slot in self.retired:
            return "retired"
        if self.blocked:
            return "waiting"
        if self.remaining[slot]:
            # A grant pays this client, but only the compositor can ask
            # it for a frame. Report the same pause to Drawterm and Fennel.
            if slot and self.names[slot] and not self.remaining[0]:
                return "paused"
            return "active"
        return "unfunded" if self.sponsors[slot]=="-" else "exhausted"

    def views(self):
        tiles = {}
        for i in CHANNELS:
            if self.names[i] and self.frames[i]:
                tiles[self.names[i]] = (self.state(i), self.frames[i])
        return tiles
