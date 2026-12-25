"""Headless IRQ and sponsor tests using private QEMU Ethernet socket pairs."""
from pathlib import Path
import argparse
import os
import re
import socket
import struct
import subprocess
import tempfile
import time

ROOT = Path(__file__).resolve().parents[2]
BUILD = ROOT / "build"
NET = BUILD / "net/initial"
TICKET = 2**64 - 9
BODY = b"keel with no serial command"


def checksum(data):
    data += b"\0" * (len(data) % 2)
    total = sum(struct.unpack(f"!{len(data)//2}H", data))
    while total > 65535:
        total = (total & 65535) + (total >> 16)
    return 65535 - total


def frame(reply):
    mac = bytes.fromhex("525400cade01 020000000001")
    ips = bytes([192, 0, 2, 1, 192, 0, 2, 2])
    ports = 40001, 7001
    if reply:
        mac = mac[6:] + mac[:6]
        ips = ips[4:] + ips[:4]
        ports = ports[::-1]
    n = len(BODY) + 8
    udp = struct.pack("!4H", *ports, n, 0) + (BODY.upper() if reply else BODY)
    pseudo = ips + struct.pack("!BBH", 0, 17, n)
    udp = udp[:6] + struct.pack("!H", checksum(pseudo + udp) or 65535) + udp[8:]
    ip = struct.pack("!BBHHHBBH", 69, 0, 20 + n, 17, 0, 55, 17, 0) + ips
    ip = ip[:10] + struct.pack("!H", checksum(ip)) + ips
    return mac + b"\x08\x00" + ip + udp


def exact(link, size):
    data = bytearray()
    while len(data) < size:
        part = link.recv(size - len(data))
        if not part:
            raise EOFError("guest exited")
        data += part
    return data


def run(folder, cpus, mode, translated):
    trace = folder / "irq.log"
    uart, serial = socket.socketpair()
    wire, nic = socket.socketpair()
    args = ["qemu-system-aarch64", "-machine", "virt,gic-version=3,highmem=off,iommu=smmuv3",
            "-accel", mode, "-cpu", "host" if mode == "hvf" else "cortex-a53",
            "-smp", str(cpus), "-m", "1G", "-nodefaults", "-display", "none", "-no-reboot",
            "-serial", "stdio", "-netdev", f"socket,id=link,fd={nic.fileno()}",
            "-device", "virtio-net-pci,addr=1.0,netdev=link,mac=52:54:00:ca:de:01,"
            "disable-legacy=on,vectors=0,iommu_platform=" + ("on" if translated else "off"),
            "-kernel", NET / "network.img"]
    if mode == "tcg":
        args += ["-d", "int", "-D", trace]
    with uart, serial, wire, nic, subprocess.Popen(args, stdin=serial, stdout=serial,
                                                  pass_fds=(nic.fileno(),)) as proc:
        serial.close()
        nic.close()
        uart.settimeout(10)
        wire.settimeout(5)

        def read(n):
            return struct.unpack(f"<{n}Q", exact(uart, n * 8))

        def send(*words):
            uart.sendall(struct.pack(f"<{len(words)}Q", *words))

        def quiet():
            if mode == "tcg":
                time.sleep(0.1)
                pos = trace.stat().st_size
                time.sleep(0.3)
                assert trace.stat().st_size == pos, "traps continued while idle"

        try:
            if not translated:
                assert not uart.recv(1) and proc.wait(timeout=5) == 0
                print("PASS board refused a device without ACCESS_PLATFORM")
                return
            tag, online, hz = read(3)
            assert tag == 0x43414445544E08 and online == cpus and hz > 0
            send(2**64 - 1)
            for i, name in enumerate(("nic", "ipv4", "udp", "service"), 1):
                elf = (NET / (name + ".elf")).read_bytes()
                send(len(elf))
                uart.sendall(re.sub(b"\0{1,255}", lambda m: bytes([0, len(m[0])]), elf))
                assert read(1) == (i,)
            assert read(4) == (0x43414445544E02, 0x43414445540F, hz, 183)
            amount = hz // 10
            for i in range(1, 5):
                send(TICKET, 0, i, amount, 0)
                sample = read(14 + cpus)
                assert sample[:2] == (0, TICKET) and 0 < sample[3+i] <= amount
            quiet()
            # Do not touch the UART between injecting this frame and seeing
            # the entire reply. Only the device can wake the waiting guest.
            request = frame(False)
            wire.sendall(struct.pack("!I", len(request)) + request)
            size, = struct.unpack("!I", exact(wire, 4))
            assert size == len(request)
            reply = exact(wire, size)
            assert reply[:14] == frame(True)[:14] and checksum(reply[14:34]) == 0
            assert reply[26:] == frame(True)[26:], reply
            quiet()
            send(TICKET, 1, 0, 0, 0)
            after = read(14 + cpus)
            assert after[3] > sample[3] and after[12:14] == (1, 1)
            assert all(0 < a < b for a, b in zip(after[4:8], sample[4:8]))
            send(0, 0, 0, 0, 0)
            for i in range(4):
                receipt = read(10)
                assert receipt[0] == i + 1 and receipt[5] == after[4+i]
                assert receipt[4] + receipt[5] == amount and receipt[7] == 20 + 2*i
            assert proc.wait(timeout=5) == 0
            extra = " and quiet trap trace" if mode == "tcg" else ""
            print(f"PASS {mode} {cpus} CPUs: IRQ-only wake, UDP reply, four refunds{extra}")
        finally:
            if proc.poll() is None:
                proc.kill()
                proc.wait()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", nargs="?", default="tcg", choices=("tcg", "hvf"))
    parser.add_argument("--cpus", type=int, default=4, choices=range(4, 37), metavar="4..36")
    args = parser.parse_args()
    kernel = (BUILD / "native/initial/kernel.img").read_bytes().ljust(0x20000, b"\0")
    assert (NET / "network.img").samefile(BUILD / "display/live.img")
    assert (BUILD / "display/live.img").read_bytes()[:0x20000] == kernel
    assert (BUILD / "display/desktop.img").read_bytes().startswith((BUILD / "display/live.img").read_bytes())
    print("PASS desktop and network share the same bootstrap prefix and standalone privileged bytes")
    with tempfile.TemporaryDirectory() as folder:
        run(Path(folder), args.cpus, args.mode, False)
        run(Path(folder), args.cpus, args.mode, True)
        subprocess.run(["./spaces/repl.sh", "--build"], cwd=ROOT, check=True)
        env = dict(os.environ, CADET_ACCEL=args.mode, CADET_CPUS=str(args.cpus),
                   CADET_NET_PROFILE="network")
        for name in ("refuel", "refuel-reopen"):
            subprocess.run(["build/spaces/cadet", folder, f"net/{name}.fnl"],
                           cwd=ROOT, env=env, check=True, timeout=90)
