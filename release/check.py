"""Test only the extracted preview in a temporary home, including real Drawterm."""
import argparse
import hashlib
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time
from unittest.mock import patch


def enter(t, line, timeout=15):
    t.replace(line)
    t.keyboard(b"r\r\0R\r\0")
    end = time.monotonic()+timeout
    while t.running and not t.text.endswith(">> ") and time.monotonic()<end:
        t.step(0.2)
    reply = t.text.rsplit(">> ", 2)[-2].split("\n", 1)[-1].strip()
    if not t.text.endswith(">> ") or "error:" in reply:
        raise AssertionError(t.text[-1400:])
    return reply


def run(tmp, compile_program):
    out = Path(__file__).resolve().parents[1]/"build/release"
    name = "Cadet-macos-arm64.tar.gz"
    checksum = hashlib.sha256((out/name).read_bytes()).hexdigest()
    assert (out/(name+".sha256")).read_text() == f"{checksum}  {name}\n"
    subprocess.run(["tar", "xf", out/name], cwd=tmp, check=True)
    root = tmp/"Cadet"
    home = tmp/"Test Home"
    home.mkdir()
    data = home/"Library/Application Support/Cadet"
    cache = home/"Library/Caches/Cadet/aarch64-16.1.0-1"
    os.chdir(root)
    for key in list(os.environ):
        if key.startswith("CADET_") or key == "KEEL_TOOLS":
            del os.environ[key]
    os.environ.update(HOME=str(home), PATH="/usr/bin:/bin:/opt/homebrew/bin:/usr/local/bin")
    initial = set(root.rglob("*"))
    for arg, query in (("--demo","(c.get :trial :total)"),("--repl","(+ 40 2)")):
        result = subprocess.run(["./cadet",arg],input=query+"\n",capture_output=True,text=True)
        assert result.returncode==0, result.stderr
        assert ">> 42" in result.stdout, result
    assert (data/".cadet").is_dir() and not cache.exists()
    print("PASS packaged tutorial and hosted REPL without GNAT")
    os.environ.update(CADET_BUNDLE="1", CADET_DATA_HOME=str(data), KEEL_TOOLS=str(cache),
                      CADET_DRAWTERM=str(root/"build/drawterm-cadet/drawterm"))
    sys.path.insert(0, str(root/"display"))
    import terminal
    assert Path(terminal.__file__).resolve().is_relative_to(root.resolve())
    desktop = terminal.desktop

    def test_window(t, *args):
        desktop(t, *args)
        assert enter(t, "(. (c.boot) :active)") == '"desktop-boot"'
        enter(t, "(c.fork :timepiece :preview)")
        assert enter(t, "(c.get :preview :arch)") == '"aarch64"'
        end = time.monotonic()+6
        while len(t.surfaces)<2 and time.monotonic()<end:
            t.step(0.1)
        terminal.verify_views(t, ("watch", "lab"))
        assert not cache.exists()
        print("PASS two live surfaces, boot plan and fork with empty compiler cache")
        if compile_program:
            enter(t, '(c.build :preview "display/utc.adb")', 300)
            assert (cache/"ready").is_file()
            assert len(list(cache.glob("gnat*"))) == 1
            assert enter(t, "(= (c.get :gnat :result) (c.get :preview :elf-aarch64))") == "true"
            enter(t, "(c.build :preview)")
            enter(t, "(c.surface :sky)")
            enter(t, "(c.fork-actor :clock :utc)")
            for key, value in (("program","preview"),("input","unix-time"),("surface","sky")):
                enter(t,f"(c.bind :utc :{key} :{value})")
            enter(t, "(c.start :utc)")
            enter(t, "(c.refuel :utc :time 50)")
            end = time.monotonic()+6
            while len(t.surfaces)<3 and time.monotonic()<end:
                t.step(0.1)
            terminal.verify_views(t, ("watch","lab","sky"))
            print("PASS first-build download, cached rebuild and three live guest actors")
        t.running = False

    with patch.object(terminal, "desktop", test_window), patch.object(
            sys, "argv", ["terminal.py", "--live", "--desk", "practice"]):
        terminal.main()
    assert (data/".cadet-desktops/practice/spaces.raw").is_file()
    assert set(root.rglob("*")) == initial, set(root.rglob("*"))-initial
    print("PASS saved data outside archive", checksum)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--compile", action="store_true", help="download and use the cross compiler")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="cadet preview ", dir="/tmp") as directory:
        run(Path(directory), args.compile)
