"""Boot the actual desktop, exercise its wire protocol and check idle and refill."""
import argparse
from pathlib import Path
from unittest.mock import patch
from volume import volume
import boot
import runpy
import socket
import struct
import subprocess
import tempfile
import time

BUILD = Path(__file__).resolve().parents[1] / "build"
LIVE = BUILD / "display/live"
KERNEL = BUILD / "native/initial"
WIRE = 2**64 - 9
PROGRAMS = ("display", "clock", "simulation")
ETHERNET = 0x4341444554554450
NET = BUILD/"net/initial"
peer = runpy.run_path(str(BUILD.parent/"net/initial/check.py"))


def run(folder, throttled, cpus=4):
    image = BUILD / 'display/desktop.img'
    folder = folder / f'board-{cpus}-{throttled}'
    folder.mkdir()
    trace = folder / "trace"
    if throttled:
        data = bytearray(image.read_bytes())
        # Init copies this 1 ms / 20 ms grant into an independent serial window.
        struct.pack_into("<Q", data, 0x20000 + 16, 1)
        struct.pack_into("<Q", data, 0x20000 + 40, 20)
        image = folder / "limited.img"
        image.write_bytes(data)
    args = ["qemu-system-aarch64", "-machine", "virt,gic-version=3,highmem=off,iommu=smmuv3", "-cpu", "cortex-a53",
            "-accel", "tcg", "-smp", str(cpus), "-m", "1G", "-nodefaults", "-display", "none",
            "-no-reboot", "-serial", "stdio", "-kernel", image,
            "-d", "int", "-D", trace]
    # Exercise the server variant of the installed network programs so
    # an unsolicited frame can wake the desktop. No UART executable upload.
    for role in ("nic","ipv4","udp","service"):
        (folder/f"client-{role}.elf").symlink_to(NET/f"{role}.elf")
    legacy = folder/"sponsors.sqlite"
    with volume(legacy) as ledger, volume(legacy,collection=True) as spaces:
        with patch.object(boot,"NET",folder), patch.object(boot,"LIVE",LIVE):
            boot.provision(spaces)
    for slot,disk in enumerate((ledger,spaces),2):
        args += ["-drive",f"if=none,id=d{slot},format=raw,file={disk}","-device",
                 f"virtio-blk-pci,addr={slot}.0,drive=d{slot},iommu_platform=on,disable-legacy=on,vectors=0"]
    link, guest = socket.socketpair()
    wire, nic = socket.socketpair()
    args += ["-netdev", f"socket,id=link,fd={nic.fileno()}", "-device",
             "virtio-net-pci,addr=1.0,netdev=link,mac=52:54:00:ca:de:01,"
             "disable-legacy=on,vectors=0,iommu_platform=on"]
    with link, guest, wire, nic, subprocess.Popen(args, stdin=guest, stdout=guest,
                                                pass_fds=(nic.fileno(),)) as proc:
        nic.close()
        wire.settimeout(5)
        guest.close()
        link.settimeout(15)

        def read(count):
            data = bytearray()
            while len(data) < 8 * count:
                part = link.recv(8 * count - len(data))
                if not part:
                    raise EOFError("guest exited")
                data += part
            return struct.unpack(f"<{count}Q", data)

        def send(*words):
            link.sendall(struct.pack(f"<{len(words)}Q", *words))

        try:
            tag, online, hz = read(3)
            assert (tag, online) == (0x43414445544E08, cpus) and hz > 0
            send(2**64 - 2, 1, 0)
            assert read(7)==(9,10,1,5,6,7,8)
            for i in range(4):
                result = read(24)
                assert result[0]==int(i==3) and result[-2:]==(0,0)
            assert read(4) == (0x43414445544E02, 0x43414445540F, hz, 183)
            def ledger_request(op,slot,ms,ref,actor):
                send(0x4341444554424F4B,0,0,0,0)
                link.sendall(struct.pack("<8Q32x41s41s41s37x",op,slot,ms,1,0,0,0,1,
                                         b"tests",ref,actor.encode()))
                return read(48)
            def reserve(slot):
                name = (PROGRAMS+("", "nic","ipv4","udp","application"))[slot]
                assert ledger_request(0,slot,100,f"grant-{slot}".encode(),name)[0]==1
            ledger_request(6,0,1000,b"initial","user")
            amount = hz // 10
            for target in range(1, 4):
                reserve(target-1)
                send(WIRE, 0, target, amount, 0)
                reply = read(15 + cpus)
                assert reply[:2] == (0, WIRE) and 0 < reply[3 + target] <= amount, reply
            for target in range(1, 5):
                reserve(target+3)
                send(ETHERNET, 0, target, amount, 0)
                baseline = read(14 + cpus)
                assert baseline[:2] == (0, ETHERNET) and baseline[3+target]
            send(WIRE, 0, 0, 0, 33, 3 * 86400 + 123, 0, 0, 0)
            reply = read(15 + cpus)
            assert reply[12] == 1 and reply[-1] == 0, reply
            cutoffs, resumed, serial_id, schedulers = reply[8:12]
            assert serial_id > 1 and schedulers == cpus and resumed <= cutoffs, reply
            assert reply[14] and any(reply[15:-1]), "missing completed local scheduler turn"
            if not throttled:
                # Hold both time inputs constant. The simulation should keep
                # spending its own credit while the clock sleeps. Check both
                # the actual serial updates and the placement samples.
                clock_left = reply[5]
                cores = set()
                # Affinity is opportunistic. Sample enough frames to see
                # migration without requiring a prescribed CPU sequence.
                for frame in range(161):
                    if frame:
                        send(WIRE, frame, 0, 0, 33, 3 * 86400 + 123, 0, 0, 0)
                        reply = read(15 + cpus)
                    assert reply[12] == frame + 1 and reply[5] == clock_left, reply
                    send(WIRE, frame, 0, 0, 2**64 - 1)
                    assert read(15 + cpus)[12] == frame + 1
                    length, header = read(2)
                    mask, display, clock, simulation, third, version = struct.unpack(
                        "<B4B3s", struct.pack("<Q", header))
                    assert version == b"\x01DC" and third == 0
                    assert all(0 < core < cpus for core in (display, clock, simulation))
                    cores.add(simulation)
                    assert mask == (0 if frame == 0 else 3 if frame == 1 else 2), (frame, mask)
                    assert length == 8 + 584 * bin(mask).count("1"), length
                    if mask & 1:
                        assert read(73)[0] == 1
                    if mask & 2:
                        assert read(73)[0] == frame
                    if frame >= 40 and len(cores) > 1:
                        break
                assert len(cores) > 1 and reply[3] > 0, (cores, reply)
                assert all(reply[14 + k] for k in cores), reply
                print("PASS fixed time, unchanged clock credit, simulation tickets 1 through", frame,
                      "on CPUs", sorted(cores))
                time.sleep(0.1)
                size = trace.stat().st_size
                time.sleep(1.1)
                assert trace.stat().st_size == size, "exceptions while idle"
                packet = peer["frame"](False)
                wire.sendall(struct.pack("!I",len(packet))+packet)
                length, = struct.unpack("!I",peer["exact"](wire,4))
                assert length == len(packet)
                answer = peer["exact"](wire,length)
                assert answer[26:] == peer["frame"](True)[26:]
                send(ETHERNET,1,0,0,0)
                sample = read(14+cpus)
                assert sample[12:14] == (1,1) and sample[3]>0
                assert all(0<a<b for a,b in zip(sample[4:8],baseline[4:8]))
                send(WIRE,frame,0,0,0)
                assert read(15+cpus)[4:8] == reply[4:8]
                print("PASS Ethernet alone woke the idle desktop, drawing balances unchanged")
            send(0, 0, 0, 0, 0)
            receipts = [read(10) for _ in PROGRAMS]
            for number, row in enumerate(receipts, 1):
                assert row[0] == number and row[4] > 0 and row[4] + row[5] == amount, row
                assert 1 <= row[6] < cpus and row[7] == 18 + 2 * number, row
            for number in range(5,9):
                row = read(10)
                assert row[0] == number and row[4]+row[5] == amount and row[7] == 18+2*number
            assert proc.wait(timeout=5) == 0
            events = trace.read_text()
            if throttled:
                # These counts come from the caller of Run(serial). Timer
                # interrupts alone cannot identify the actor that ran out.
                assert cutoffs >= resumed > 0, reply
                print("PASS serial actor", serial_id, "cutoffs", cutoffs, "resumed exchanges", resumed)
            else:
                for cpu in cores:
                    assert f"[SVC] on CPU {cpu}\n" in events, "missing worker trap"
                print("PASS worker traps, tickless idle across grant periods, wake and refunds")
        finally:
            if proc.poll() is None:
                proc.kill()


def overlap(folder, cpus):
    # Swap only the user program. A test coordinator immediately retries
    # the empty serial grant, then delegates work before the refill.
    data = bytearray(LIVE.with_suffix(".img").read_bytes()[:0x21000])
    struct.pack_into("<Q", data, 0x20000 + 32, 1)  # test program has no PCI grant
    data += (BUILD / "display/initial/exercise.bin").read_bytes()
    struct.pack_into("<Q", data, 0x20000 + 16, 1)
    struct.pack_into("<Q", data, 0x20000 + 40, 100)
    image = folder / "overlap.img"
    image.write_bytes(data)
    out = subprocess.check_output([
        "qemu-system-aarch64", "-machine", "virt,gic-version=3", "-cpu", "cortex-a53",
        "-accel", "tcg", "-smp", str(cpus), "-m", "1G", "-nodefaults", "-display", "none",
        "-nic", "none", "-no-reboot", "-serial", "stdio", "-kernel", image], timeout=30)
    payload = struct.pack("<448Q", *range(448))
    assert len(out) > 32 and len(out) % len(payload) == 32, len(out)
    assert out[:-32] == payload * (len(out) // len(payload)), "duplicated or missing UART bytes"
    first, done, deadline, cpu = struct.unpack("<4Q", out[-32:])
    assert first < done < deadline and 0 < cpu < cpus, (first, done, deadline, cpu)
    print("PASS serial retry refused, independent worker on CPU", cpu,
          "finished before renewal", first, "<", done, "<", deadline, "and exact output resumed")


def outage(folder, cpus, mode="tcg"):
    # Production launch, Run/Stop, queue and local policy. The EL0 test
    # stages a race for a suspended job, then burns the CPU 0 allowance.
    data = bytearray(LIVE.with_suffix(".img").read_bytes()[:0x21000])
    struct.pack_into("<Q", data, 0x20000 + 32, 1)  # test program has no PCI grant
    data += (BUILD / "display/initial/outage.bin").read_bytes()
    image = folder / "outage.img"
    image.write_bytes(data)
    out = subprocess.check_output([
        "qemu-system-aarch64", "-machine", "virt,gic-version=3",
        "-cpu", "host" if mode == "hvf" else "cortex-a53", "-accel", mode,
        "-smp", str(cpus), "-m", "1G", "-nodefaults", "-display", "none",
        "-nic", "none", "-no-reboot", "-serial", "stdio", "-kernel", image], timeout=15)
    assert len(out) == 13 * 8, (len(out), cpus)
    (cutoff, start, cpu, end, saved, deadline, resumed, steals,
     result, grant, refund, misses, turns) = struct.unpack("<13Q", out)
    assert 0 < cutoff < start < end < deadline <= resumed, (cutoff, start, end, deadline, resumed)
    assert cpu in (2, cpus - 1) and 1 <= steals <= turns and misses >= 1
    assert saved == result == 42 and turns == 7 and 0 < refund < grant
    print(f"PASS {mode} {cpus} CPUs, PE {cpu} stole from 1, {misses} lost claim(s), "
          f"{turns} turns while CPU 0 throttled, 42 once, {grant-refund} spent + {refund} returned")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--outage", choices=("tcg", "hvf"), help="only run the CPU 0 cutoff race")
    parser.add_argument("--cpus", type=int, choices=range(4, 37), metavar="4..36")
    args = parser.parse_args()
    if args.cpus and not args.outage:
        parser.error("--cpus applies to --outage")
    image = (BUILD / "display/live.img").read_bytes()
    assert image.startswith((KERNEL / "kernel.img").read_bytes())
    assert (BUILD/"display/desktop.img").read_bytes().startswith(image)
    # Limit the duration of a throttle stall as well as the average rate.
    _, _, grant, _, _, period = struct.unpack_from("<6Q", image, 0x20000)
    assert 0 < period <= 16 and grant * 4 == period, (grant, period)
    assert (LIVE / "kernel.bin").read_bytes() == (KERNEL / "kernel.bin").read_bytes()
    print("PASS identical privileged desktop and initial-actor kernel")
    with tempfile.TemporaryDirectory() as directory:
        if args.outage:
            outage(Path(directory), args.cpus or 4, args.outage)
        else:
            run(Path(directory), False)
            run(Path(directory), True)
            run(Path(directory), False, 36)
            for cpus in (4, 36):
                overlap(Path(directory), cpus)
                outage(Path(directory), cpus)
