"""Boot the actual desktop, exercise its wire protocol and check idle and refill."""
from pathlib import Path
import re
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


def run(folder, throttled):
    image = LIVE.with_suffix(".img")
    trace = folder / "trace"
    if throttled:
        data = bytearray(image.read_bytes())
        # Only change the initial actor's board grant, to 1 ms every 20 ms.
        struct.pack_into("<Q", data, 0x20000 + 16, 1)
        struct.pack_into("<Q", data, 0x20000 + 40, 20)
        image = folder / "limited.img"
        image.write_bytes(data)
    args = ["qemu-system-aarch64", "-machine", "virt,gic-version=3", "-cpu", "cortex-a53",
            "-accel", "tcg", "-smp", "4", "-m", "1G", "-nodefaults", "-display", "none",
            "-nic", "none", "-no-reboot", "-serial", "stdio", "-kernel", image,
            "-d", "int", "-D", trace]
    link, guest = socket.socketpair()
    with link, guest, subprocess.Popen(args, stdin=guest, stdout=guest) as proc:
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
            tag, cpus, hz = read(3)
            assert (tag, cpus) == (0x43414445544E08, 4) and hz > 0
            send(2**64 - 1)
            for number, name in enumerate(PROGRAMS, 1):
                elf = (LIVE / (name + ".elf")).read_bytes()
                send(len(elf))
                link.sendall(re.sub(b"\0{1,255}", lambda m: bytes([0, len(m[0])]), elf))
                assert read(1) == (number,)
            assert read(4) == (0x43414445544E02, 0x43414445540F, hz, 183)
            amount = hz // 10
            for target in range(1, 4):
                send(WIRE, 0, target, amount, 0)
                reply = read(19)
                assert reply[:2] == (0, WIRE) and 0 < reply[3 + target] <= amount, reply
            send(WIRE, 0, 0, 0, 33, 3 * 86400 + 123, 0, 0, 0)
            reply = read(19)
            assert reply[12] == 1 and reply[-1] == 0, reply
            if not throttled:
                # Hold both time inputs constant. The simulation should keep
                # spending its own credit while the clock sleeps. Check both
                # the actual serial updates and the placement samples.
                clock_left = reply[5]
                cores = set()
                for frame in range(10):
                    if frame:
                        send(WIRE, frame, 0, 0, 33, 3 * 86400 + 123, 0, 0, 0)
                        reply = read(19)
                    assert reply[12] == frame + 1 and reply[5] == clock_left, reply
                    send(WIRE, frame, 0, 0, 2**64 - 1)
                    assert read(19)[12] == frame + 1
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
                assert cores == {1, 2, 3}, cores
                print("PASS fixed time, unchanged clock credit, simulation tickets 1–9 on CPUs", sorted(cores))
                time.sleep(0.1)
                size = trace.stat().st_size
                time.sleep(1.1)
                assert trace.stat().st_size == size, "exceptions while idle"
            send(0, 0, 0, 0, 0)
            receipts = [read(10) for _ in PROGRAMS]
            for number, row in enumerate(receipts, 1):
                assert row[0] == number and row[4] > 0 and row[4] + row[5] == amount, row
                assert 1 <= row[6] < cpus and row[7] == 18 + 2 * number, row
            assert proc.wait(timeout=5) == 0
            events = trace.read_text()
            if throttled:
                # CPU 0 takes only preemption IRQs at EL0. UART and SGI
                # wakes are polled at EL1 after WFI with exceptions masked.
                count = events.count("[IRQ] on CPU 0")
                assert count > 0, "did not exhaust initial grant"
                print("PASS initial actor resumed after exhaustion, CPU 0 timer traps", count)
            else:
                for cpu in cores:
                    assert f"[SVC] on CPU {cpu}\n" in events, "missing worker trap"
                print("PASS worker traps, tickless idle across grant periods, wake and refunds")
        finally:
            if proc.poll() is None:
                proc.kill()


if __name__ == "__main__":
    image = LIVE.with_suffix(".img").read_bytes()
    assert image.startswith((KERNEL / "kernel.img").read_bytes())
    # Limit the duration of a throttle stall as well as the average rate.
    _, _, grant, _, _, period = struct.unpack_from("<6Q", image, 0x20000)
    assert 0 < period <= 16 and grant * 4 == period, (grant, period)
    assert (LIVE / "kernel.bin").read_bytes() == (KERNEL / "kernel.bin").read_bytes()
    print("PASS identical privileged desktop and initial-actor kernel")
    with tempfile.TemporaryDirectory() as directory:
        run(Path(directory), False)
        run(Path(directory), True)
