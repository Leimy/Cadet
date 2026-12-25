"""Build a clean Apple silicon preview from the Git index and a pinned Drawterm."""
from hashlib import sha256
import os
from pathlib import Path
import platform
import re
import shutil
import subprocess
import tarfile
import tempfile

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "build/release"
DRAW = "d874889eb3b438c2f31e91915cf5e4d0a1763c1f"
TARGET = "15.0"
MAC = ("build/spaces/cadet", "build/storage/store", "build/display/paper",
       "build/drawterm-cadet/drawterm")
# Include only the desktop, hosted shell, drawing SDK and first-install inputs.
FILES = """
release/compiler.py tools.sh env.sh native/link.sh
build/native/actor.ld build/native/crt0.o build/native/libcadet.a
build/display/desktop.img build/display/live/canvas.o build/display/live/space_station.o
build/display/live/clock.source build/display/live/simulation.source
build/display/live/display.elf build/display/live/clock.elf build/display/live/simulation.elf
build/net/initial/client-nic.elf build/net/initial/client-ipv4.elf
build/net/initial/client-udp.elf build/net/initial/client-service.elf
build/policy/fennel
display/terminal.py display/boot.py display/volume.py display/host.py display/live.py
display/funding.py display/receive.py display/funding.lua net/drawterm.py
display/live-build.sh display/sketch.adb display/utc.adb
display/live/canvas.ads display/live/space_station.ads
display/live/clock_face.ads display/live/clock_face.adb
disk/api.lua sql/api.lua spaces/demo.fnl spaces/guest.lua spaces/ledger_space.lua spaces/compiler.lua
spaces/collection.lua spaces/desk.lua spaces/discovery.lua spaces/formulas.lua
spaces/inputs.lua spaces/ledgers.lua spaces/live_spaces.lua spaces/receipt_wire.lua
spaces/records.lua spaces/shared.lua spaces/space.lua spaces/supervision.lua
""".split()


def run(*args, cwd):
    subprocess.run(args, cwd=cwd, check=True)


def build(src):
    run("git", "checkout-index", "--all", "--prefix="+str(src)+"/", cwd=ROOT)
    # Seed only verified third-party downloads. Never reuse local binaries.
    for item in ("build/lua/lua-5.4.8.tar.gz", "build/policy/fennel",
                 "build/sql/sqlite.zip", "build/sql/compiler-rt.tar.xz"):
        if (ROOT/item).is_file():
            (src/item).parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(ROOT/item, src/item)
    run("./display/live-build.sh", cwd=src)
    run("./spaces/repl.sh", "--build", cwd=src)
    run("cc", "-Wall", "-Werror", "-fobjc-arc", "-framework", "Cocoa",
        "display/paper.m", "-o", "build/display/paper", cwd=src)
    draw = src/"build/drawterm-cadet"
    origin = ROOT/"build/drawterm-cadet"
    if not (origin/".git").exists():
        origin = src/"drawterm-source"
        run("git", "clone", "--branch", "leimy", "https://github.com/Leimy/drawterm.git",
            origin, cwd=src)
    draw.mkdir()
    run("git", "archive", "-o", src/"drawterm.tar", DRAW, cwd=origin)
    run("tar", "xf", src/"drawterm.tar", cwd=draw)
    run("make", "-j4", "CONF=osx-cocoa", cwd=draw)


def assemble(src, dest):
    for item in (*MAC, *FILES):
        (dest/item).parent.mkdir(parents=True, exist_ok=True)
        shutil.copy(src/item, dest/item)
    shutil.copy(src/"release/cadet", dest/"cadet")
    start = (src/"release/START.md").read_text()
    (dest/"README.md").write_text(start.replace("../Getting%20Started.md","Getting%20Started.md"))
    for item in MAC:
        exe = dest/item
        run("strip", "-S", exe, cwd=dest)
        run("codesign", "--force", "--sign", "-", exe, cwd=dest)
        run("codesign", "--verify", "--strict", exe, cwd=dest)
        run("lipo", "-verify_arch", "arm64", exe, cwd=dest)
        for line in subprocess.check_output(["otool", "-L", exe], text=True).splitlines()[1:]:
            if not line.strip().startswith(("/usr/lib/", "/System/Library/")):
                raise SystemExit("Unexpected host dependency: "+line)
        loads = subprocess.check_output(["vtool", "-show-build", exe], text=True)
        if not re.search(r"minos\s+15\.0\b", loads):
            raise SystemExit(loads)
    notices = dest/"Notices"
    notices.mkdir()
    shutil.copyfile(src/"build/drawterm-cadet/LICENSE", notices/"Drawterm.txt")
    shutil.copyfile(src/"build/sql/compiler-rt-21.1.8.src/LICENSE.TXT", notices/"LLVM.txt")
    lua = (src/"build/lua/lua-5.4.8/src/lua.h").read_text()
    license_text = lua[lua.index("* Copyright (C)"):].split("******")[0]
    (notices/"Lua.txt").write_text(license_text)
    terms = license_text[license_text.index("* Permission is hereby granted"):]
    (notices/"Fennel.txt").write_text("Fennel 1.5.3 — MIT\nCopyright Calvin Rose and contributors\n\n"+terms)
    guide = (src/"Getting Started.md").read_text()
    guide = re.sub(r"New checkout\?.*?\n", "From the extracted Cadet folder, start a disposable demo.\n", guide)
    guide = re.sub(r"Press \*\*Ctrl-D\*\* to leave the demo\..*?\n",
                   "Press **Ctrl-D** to leave the demo. Open the practice desktop.\n", guide)
    guide = guide.replace("./spaces/repl.sh --demo", "./cadet --demo")
    guide = guide.replace("./display/terminal.sh --live", "./cadet")
    guide = re.sub(r"\]\((display|spaces)/", r"](https://github.com/Leimy/Cadet/blob/codex/keel/\1/", guide)
    (dest/"Getting Started.md").write_text(guide)
    for path in dest.rglob("*"):
        if path.is_symlink() or path.name.startswith("."):
            raise SystemExit(f"Unexpected package entry {path}")
        if path.is_file():
            data = path.read_bytes()
            if b"/Users/" in data or os.fsencode(src) in data:
                raise SystemExit(f"Local build path in {path.relative_to(dest)}")


def main():
    if platform.system() != "Darwin" or platform.machine() != "arm64":
        raise SystemExit("Build on an Apple silicon Mac")
    os.environ.setdefault("KEEL_TOOLS", str(ROOT/".tools"))
    os.environ["MACOSX_DEPLOYMENT_TARGET"] = TARGET
    os.environ.pop("CADET_BUNDLE", None)
    OUT.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir="/tmp") as tmp:
        src, dest = Path(tmp)/"src", Path(tmp)/"Cadet"
        src.mkdir()
        build(src)
        assemble(src, dest)
        archive = OUT/"Cadet-macos-arm64.tar.gz"
        with tarfile.open(archive, "w:gz") as out:
            out.add(dest, arcname="Cadet")
        checksum = sha256(archive.read_bytes()).hexdigest()+"  "+archive.name+"\n"
        (OUT/(archive.name+".sha256")).write_text(checksum)
        print(checksum, end="")


if __name__ == "__main__":
    main()
