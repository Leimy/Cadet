"""Install one immutable painter segment and boot Keel on Apple Virtualization."""
import os
from pathlib import Path
import struct
import subprocess
import sys
import tempfile

from receive import W, H

HERE = Path(__file__).resolve().parent
BUILD = HERE.parent / "build/display"


def install(image, elf, theme):
    if not 120 <= len(elf) <= 65536 or elf[:7] != b'\x7fELF\x02\x01\x01':
        raise ValueError("expected a 64-bit little-endian painter ELF")
    if struct.unpack_from("<HHIQQ", elf, 16) != (2, 183, 1, 0, 64) or \
            struct.unpack_from("<HHH", elf, 52) != (64, 56, 1):
        raise ValueError("expected one AArch64 painter segment at zero")
    kind, flags, offset, va, pa, size, mem, align = struct.unpack_from("<II6Q", elf, 64)
    if (kind, flags, offset, va, pa, mem, align) != (1, 5, 4096, 0, 0, size, 4096) or \
            not 4 <= size <= 32764 or offset+size > len(elf):
        raise ValueError("bad painter segment")
    if len(image) <= 98304 or any(image[65536:98304]):
        raise ValueError("bad boot template")
    selector = ('dusk', 'night', 'dawn').index(theme)
    return (image[:65536] + elf[offset:offset+size].ljust(32764, b'\0') +
            struct.pack('<I', selector) + image[98304:])


def run(elf, theme="dusk", template=None):
    launcher = os.environ.get('NINE_VZ', str(Path.home() / 'srcs/9vz/9vz'))
    with tempfile.TemporaryDirectory(prefix='keel-draw-') as tmp:
        boot, frame = Path(tmp)/'keel.img', Path(tmp)/'frame'
        boot.write_bytes(install((template or BUILD/'vz.img').read_bytes(), elf, theme))
        args = [launcher, '-nonet', '-cpus', '1', '-mem', '1', '-kernel', boot,
                '-console', '-drawterm', HERE/'receive.py', '-consolelog', '']
        proc = subprocess.Popen(args, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                                stderr=subprocess.PIPE, env=dict(os.environ, CADET_FRAME=str(frame)))
        try:
            _, log = proc.communicate(timeout=8)
        except subprocess.TimeoutExpired:
            proc.kill()
            _, log = proc.communicate(timeout=3)
            raise RuntimeError("Keel stopped responding\n"+log.decode())
        if proc.returncode or b'state: stopped' not in log or not frame.exists():
            raise RuntimeError("Keel did not deliver a frame\n"+log.decode())
        pixels = frame.read_bytes()
        if len(pixels) != W*H*4:
            raise ValueError("incomplete frame")
        return pixels


def drawterm():
    local = HERE.parent / "build/drawterm-cadet/drawterm"
    default = local if local.is_file() else Path.home() / "srcs/drawterm/drawterm"
    return os.environ.get("CADET_DRAWTERM", str(default))


def show(name, theme, pixels):
    import socket
    endpoint = os.getenv("CADET_DISPLAY")
    if endpoint:
        with socket.socket(socket.AF_UNIX) as link:
            link.settimeout(10)
            link.connect(endpoint)
            link.sendall((name+" "+theme+"\n").encode()+pixels)
            if link.recv(1) != b"\x06":
                raise RuntimeError("the terminal did not accept the surface")
        return

    # Standalone Fennel sessions get a temporary window of their own.
    import time
    sys.path.insert(0, str(HERE.parent/"net"))
    from drawterm import window
    with window(drawterm()) as screen:
        if screen.w < W or screen.h < H:
            raise ValueError("window smaller than the surface")
        canvas = bytearray(b"\x26\x20\x12\xff" * (screen.w*screen.h))
        for y in range(H):
            pos = 4*((y+(screen.h-H)//2)*screen.w + (screen.w-W)//2)
            canvas[pos:pos+W*4] = pixels[y*W*4:(y+1)*W*4]
        screen.present(bytes(canvas))
        screen.verify()
        time.sleep(3)


if __name__ == "__main__":
    import re
    name, theme = sys.argv[1:]
    if not re.fullmatch(r'[a-z][a-z0-9-]{0,39}', name):
        sys.exit("invalid surface name")
    show(name, theme, run(sys.stdin.buffer.read(65537), theme))
