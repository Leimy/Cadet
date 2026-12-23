"""Headless boundary and namespace checks. Run after display/build.sh."""
import io
import os
from pathlib import Path
import struct
import subprocess
import tempfile
from host import HERE, BUILD, install
from receive import W, H, receive


def rejects(f, *args):
    try:
        f(*args)
    except ValueError:
        return
    raise AssertionError("invalid input was accepted")


def editing():
    from terminal import Terminal
    t = Terminal(None, None, None, None, "test")
    t.replace("clock λ")
    t.keyboard("r\uf017\0ra\0R\uf017\0r\uf012\0r\uf017\0rk\0R\uf017\0".encode())
    assert (t.line, t.pos, t.killed) == ("c", 1, "lock λ")
    t.keyboard(b"r\x0b\0r\x19\0")
    assert (t.line, t.pos) == ("clock λ", 7)
    t.keyboard(b"r\x01\0r\x05\0r\x0b\0")
    assert t.line == "clock λ" and t.pos == 7
    print("PASS Ctrl-A/E, kill through end, empty kill and yank")


def stream():
    pixels = b'\x33\x44\x55\xff' * W
    raw = b"".join(b"y" + struct.pack("<Iiiii", 0, 0, y, W, y+1) + pixels
                   for y in range(H)) + b"v"
    assert receive(io.BytesIO(raw)) == pixels*H
    for pos in (0, 1, 5, 9, 13, 17, 24, 21+W*4, len(raw)-1):
        altered = bytearray(raw)
        altered[pos] ^= 1
        rejects(receive, io.BytesIO(altered))
    rejects(receive, io.BytesIO(raw[:-2]))
    print("PASS image ID, row, extent, alpha, frame completion and truncation")


def elf():
    vz = (BUILD/"vz.img").read_bytes()
    scene = (BUILD/"scene.elf").read_bytes()
    loaded = install(vz,scene,"night")
    assert loaded[:65536] == vz[:65536] and loaded[98304:] == vz[98304:]
    assert loaded[98300:98304] == b"\x01\x00\x00\x00"
    for pos in (4, 18, 24, 56, 68, 72, 80, 96, 104, 112):
        altered = bytearray(scene)
        altered[pos] ^= 1
        rejects(install, vz, altered, "dusk")
    rejects(install, vz, scene, "unknown")
    print("PASS only the painter slot changes and malformed ELFs are refused")


def namespaces():
    with tempfile.TemporaryDirectory() as root:
        fnl = Path(root)/"test.fnl"
        def session(code):
            fnl.write_text(code)
            subprocess.run(["build/spaces/cadet",root,fnl], check=True)
        session("""
(cadet.painter)
(cadet.surface :sky)
(cadet.surface :harbor)
(cadet.bind :artist :program :painter)
(assert (not (pcall cadet.draw :artist)))
(cadet.bind :artist :surface :main)
(assert (not (pcall cadet.draw :artist)))
(cadet.bind :artist :surface :sky)
(cadet.fork-actor :artist :other)
(cadet.bind :other :surface :harbor)
(cadet.compact :ns_artist)
""")
        session("""
(assert (= :sky (. (cadet.bindings :artist) :surface)))
(assert (= :harbor (. (cadet.bindings :other) :surface)))
(assert (= :painter (. (cadet.bindings :other) :program)))
(assert (not (pcall cadet.surface :main)))
(assert (not (pcall cadet.draw :artist :unknown)))
(cadet.remove :ns_other :surface)
(assert (not (pcall cadet.draw :other)))
""")
        print("PASS saved fork and bindings, missing, wrong and removed surfaces")


if __name__ == "__main__":
    os.chdir(HERE.parent)
    subprocess.run(["./spaces/repl.sh","--build"],check=True)
    editing()
    stream()
    elf()
    namespaces()
