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


def run(folder, throttled, cpus=4):
    image = LIVE.with_suffix(".img")
    trace = folder / "trace"
    if throttled:
        data = bytearray(image.read_bytes())
        # Init copies this 1 ms / 20 ms grant into an independent serial window.
        struct.pack_into("<Q", data, 0x20000 + 16, 1)
        struct.pack_into("<Q", data, 0x20000 + 40, 20)
        image = folder / "limited.img"
        image.write_bytes(data)
    args = ["qemu-system-aarch64", "-machine", "virt,gic-version=3", "-cpu", "cortex-a53",
            "-accel", "tcg", "-smp", str(cpus), "-m", "1G", "-nodefaults", "-display", "none",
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
            tag, online, hz = read(3)
            assert (tag, online) == (0x43414445544E08, cpus) and hz > 0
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
                reply = read(15 + cpus)
                assert reply[:2] == (0, WIRE) and 0 < reply[3 + target] <= amount, reply
            send(WIRE, 0, 0, 0, 33, 3 * 86400 + 123, 0, 0, 0)
            reply = read(15 + cpus)
            assert reply[12] == 1 and reply[-1] == 0, reply
            cutoffs, resumed, serial_id, schedulers = reply[8:12]
            assert serial_id > 1 and schedulers == cpus and resumed <= cutoffs, reply
            assert all(reply[14:18]), "missing completed local scheduler turn"
            if not throttled:
                # Hold both time inputs constant. The simulation should keep
                # spending its own credit while the clock sleeps. Check both
                # the actual serial updates and the placement samples.
                clock_left = reply[5]
                cores = set()
                for frame in range(max(10, cpus + 1)):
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
                assert cores == set(range(1, cpus)), cores
                assert all(reply[14:-1]), reply
                print("PASS fixed time, unchanged clock credit, simulation tickets 1 through", frame,
                      "on CPUs", sorted(cores))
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
    assert first < done < deadline and cpu == cpus - 1, (first, done, deadline, cpu)
    print("PASS serial retry refused, independent worker on CPU", cpu,
          "finished before renewal", first, "<", done, "<", deadline, "and exact output resumed")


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
        run(Path(directory), False, 36)
        for cpus in (4, 36):
            overlap(Path(directory), cpus)
