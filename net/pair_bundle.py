"""Stage only receiver test files in a disposable directory over existing SSH."""
import io
from pathlib import Path
import shlex
import shutil
import subprocess
import tarfile

# The first input is the size of a tarball made here from the allowlist
# below. The remaining stdin and stdout carry only the test control pipe.
BOOTSTRAP = """
import os, runpy, subprocess, sys, tempfile
with tempfile.TemporaryDirectory(prefix="keel-pair-") as root:
    data = sys.stdin.buffer.read(int(sys.stdin.buffer.readline()))
    subprocess.run(["tar","-xzf","-"], cwd=root, input=data, check=True)
    os.chdir(root)
    os.environ["PATH"] = root+"/bin:/opt/homebrew/bin:/usr/local/bin:"+os.environ["PATH"]
    sys.argv = ["net/"+sys.argv[2]+".py", "--server", "--accel", sys.argv[1]]
    runpy.run_path(sys.argv[0], run_name="__main__")
"""


def add_qemu(bundle):
    qemu = Path(shutil.which("qemu-system-aarch64")).resolve()
    prefix = qemu.parent.parent
    bundle.add(qemu, "qemu")
    for name in ("efi-virtio.rom", "pxe-virtio.rom"):
        bundle.add(prefix / "share/qemu" / name, "share/" + name)
    pending = [qemu]
    libraries = {}
    while pending:
        path = pending.pop()
        output = subprocess.check_output(["otool", "-L", path], text=True)
        for line in output.splitlines()[1:]:
            dep = Path(line.strip().split(" (")[0])
            if not str(dep).startswith("/opt/homebrew/"):
                continue
            target = dep.resolve()
            if dep.name in libraries:
                if target != libraries[dep.name]:
                    raise RuntimeError("ambiguous library " + dep.name)
                continue
            libraries[dep.name] = target
            bundle.add(target, "lib/" + dep.name)
            pending.append(target)
    wrapper = b"""#!/bin/sh
dir=$(cd "$(dirname "$0")"/.. && pwd)
export DYLD_LIBRARY_PATH="$dir/lib"
exec "$dir/qemu" -L "$dir/share" "$@"
"""
    entry = tarfile.TarInfo("bin/qemu-system-aarch64")
    entry.mode = 0o755
    entry.size = len(wrapper)
    bundle.addfile(entry, io.BytesIO(wrapper))


def package(portable, *, loan=False, initial=False, station=False, resident=False):
    files = ["net/pair.py", "net/pair.fnl", "disk/api.lua", "sql/api.lua", "build/policy/fennel", "build/spaces/cadet",
             "build/storage/store"]
    if initial:
        files.append("build/display/live.img")
    else:
        files += ["build/native/guest.img", "build/native/clerk.elf"]
    files += ["spaces/" + name + ".lua" for name in
              ("records", "inputs", "space", "desk", "formulas", "guest", "supervision", "ledgers",
               "compiler", "discovery", "ledger_space", "live_spaces", "receipt_wire", "shared")]
    actors = "build/net/initial/" if initial else "build/net/stack/"
    files += [actors + name + ".elf" for name in ("nic", "ipv4", "udp", "busy")]
    if station:
        files += ["net/station.fnl", actors + "service.elf"]
    if resident:
        files += ["net/resident.py", "net/shared.py", actors + "station.elf", actors + "space.elf",
                  actors + "book-entry.elf", actors + "book.elf"]
    if loan:
        files += ["net/lend.py", "net/borrow.fnl", "build/net/stack/service.elf"]
    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode="w:gz", dereference=True, compresslevel=2) as bundle:
        for path in files:
            bundle.add(path, recursive=False)
        if portable:
            add_qemu(bundle)
    return buf


def deploy(host, accel, portable, *, loan=False, initial=False, station=False):
    buf = package(portable, loan=loan, initial=initial, station=station)
    # The UDP pair also uses the SSH connection's IPv4 addresses.
    command = "python3 -u -c " + shlex.quote(BOOTSTRAP) + " " + shlex.quote(accel) + (" lend" if loan else " pair")
    return upload(host, command, buf)


def upload(host, command, buf):
    process = subprocess.Popen(["ssh", "-4", "-T", "-o", "BatchMode=yes",
                                "-o", "ConnectTimeout=8", "--", host, command],
                               stdin=subprocess.PIPE, stdout=subprocess.PIPE)
    try:
        process.stdin.write(("%d\n" % buf.tell()).encode())
        process.stdin.write(buf.getbuffer())
        process.stdin.flush()
    except BaseException:
        process.stdin.close()
        process.wait()
        raise
    return process
