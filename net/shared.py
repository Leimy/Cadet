"""Offline provisioning only. QEMU exclusively owns the volume at runtime."""
import os
from pathlib import Path
import struct
import tempfile


def volume(root, *, book=False):
    # Called under the Station's exclusive running lock. The first sector
    # in each half holds the Cadet VFS header (sql/vfs.c).
    name = "sponsors" if book else "shared"
    target = root / (name+".raw")
    legacy = root / "shared.sqlite"
    marker = root / (name+".provisioned")
    if not target.exists():
        if marker.exists():
            raise RuntimeError(f"Station volume missing. Restore {name}.raw before restarting.")
        if not book and any(Path(str(legacy)+suffix).exists() for suffix in ("-journal","-wal","-shm")):
            raise RuntimeError("Stop and recover the old SQLite owner before importing.")
        with tempfile.NamedTemporaryFile(dir=root, delete=False) as disk:
            try:
                disk.truncate(1024*1024)
                if not book and legacy.exists():
                    size = legacy.stat().st_size
                    if not 512 <= size <= 1023*512 or size%512:
                        raise RuntimeError("legacy Space does not fit the Cadet VFS")
                    data = legacy.read_bytes()
                    if not data.startswith(b"SQLite format 3\0") or len(data)!=size:
                        raise RuntimeError("invalid legacy SQLite image")
                    disk.write(struct.pack("<QQQ",0x3153465654444343,size,2**64-1-size))
                    disk.seek(512)
                    disk.write(data)
                disk.flush()
                os.fsync(disk.fileno())
                os.replace(disk.name,target)
            finally:
                Path(disk.name).unlink(missing_ok=True)
    if target.is_symlink() or not target.is_file() or target.stat().st_size!=1024*1024:
        raise RuntimeError("expected a dedicated 1 MiB Station volume")
    if not marker.exists():
        marker.touch(exist_ok=False)
        fd = os.open(root,os.O_RDONLY)
        try:
            os.fsync(fd)
        finally:
            os.close(fd)
    return str(target.resolve())
