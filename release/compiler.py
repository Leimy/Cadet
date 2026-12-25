"""Install just the pinned cross compiler on first c.build, or on request."""
import fcntl
import os
from pathlib import Path
import shutil
import subprocess
import tempfile


def install(cache):
    cache.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    with (cache.parent / "install.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        if (cache / "ready").is_file():
            print("GNAT ready in", cache)
            return
        # Stage beside the destination. Cancellation leaves no visible
        # partial installation and another desktop can retry safely.
        with tempfile.TemporaryDirectory(dir=cache.parent) as tmp:
            stage = Path(tmp) / "tools"
            subprocess.run(["./tools.sh", "--compiler"], check=True,
                           env=dict(os.environ, KEEL_TOOLS=str(stage)))
            gcc = next(stage.glob("gnat-aarch64-elf-*/bin/aarch64-elf-gcc"))
            subprocess.run([gcc, "--version"], check=True)
            rts = stage / "rts"
            (rts / "adalib").mkdir(parents=True)
            (rts / "adainclude").mkdir()
            shutil.move(str(stage / "system.ads"), rts / "adainclude/system.ads")
            for archive in stage.glob("*.tar.gz"):
                archive.unlink()
            (stage / "ready").touch()
            stage.rename(cache)
    print("GNAT installed in", cache)


if __name__ == "__main__":
    try:
        install(Path(os.environ["KEEL_TOOLS"]))
    except (OSError, subprocess.CalledProcessError, StopIteration) as error:
        raise SystemExit(f"GNAT setup failed ({error}). Retry with ./cadet --compiler.")
