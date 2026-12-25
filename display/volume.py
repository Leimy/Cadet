"""Provision the private desktop disk once. Only QEMU opens it while live."""
from contextlib import contextmanager
import fcntl
import hashlib
import os
from pathlib import Path
import struct
import shutil
import tempfile

SIZE = 1024*1024
MAGIC = 0x3153465654444343


def import_ledger(source, directory):
    # Keep the old collection intact, including committed WAL rows.
    import sqlite3
    with tempfile.TemporaryDirectory(dir=directory) as tmp:
        copy = Path(tmp)/"import.db"
        # The previous desktop is closed under the collection lock.
        # Recover any remaining WAL in a writable, disposable copy.
        for suffix in ("","-wal","-journal"):
            old=Path(str(source)+suffix)
            if old.exists():
                shutil.copyfile(old,Path(str(copy)+suffix))
        dst = sqlite3.connect(copy)
        try:
            dst.execute("PRAGMA journal_mode=DELETE")
            if dst.execute("PRAGMA quick_check").fetchall()!=[("ok",)]:
                raise ValueError("damaged desktop ledger")
            if dst.execute("SELECT 1 FROM attempts WHERE space NOT GLOB ':display:*' LIMIT 1").fetchone():
                raise ValueError("expected a dedicated desktop ledger, found unrelated jobs")
            # The program Spaces already store the ELFs. Preserve their
            # identity without copying a whole executable for every grant.
            for space,revision,image in dst.execute(
                    "SELECT space,revision,chunk FROM programs WHERE length(chunk)>0").fetchall():
                dst.execute("UPDATE programs SET chunk=? WHERE space=? AND revision=?",
                            (hashlib.sha256(image).digest(),space,revision))
            dst.commit()
            dst.execute("PRAGMA page_size=1024")
            dst.execute("VACUUM")
        finally:
            dst.close()
        data = copy.read_bytes()
        if len(data)>SIZE//2-512:
            raise ValueError("desktop ledger too large for the guest VFS")
        return struct.pack("<QQQ",MAGIC,len(data),2**64-1-len(data)),data


@contextmanager
def volume(legacy):
    legacy=Path(legacy).absolute()
    disk=legacy.with_suffix(".raw")
    marker=legacy.with_suffix(".provisioned")
    if legacy==disk or disk.is_symlink():
        raise ValueError("expected a dedicated desktop volume")
    with legacy.with_suffix(".lock").open("a") as lock:
        fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
        if not disk.exists():
            if marker.exists():
                raise RuntimeError(f"missing desktop ledger, restore {disk}")
            with tempfile.NamedTemporaryFile(dir=disk.parent,delete=False) as f:
                try:
                    f.truncate(SIZE)
                    # A provisioned volume always has a main-file header,
                    # even before the first successful guest boot.
                    f.write(struct.pack('<QQQ',MAGIC,0,2**64-1))
                    if legacy.exists():
                        f.seek(0)
                        header,data=import_ledger(legacy,disk.parent)
                        f.write(header)
                        f.seek(512)
                        f.write(data)
                    f.flush()
                    os.fsync(f.fileno())
                    os.replace(f.name,disk)
                finally:
                    Path(f.name).unlink(missing_ok=True)
        if not disk.is_file() or disk.stat().st_size!=SIZE:
            raise RuntimeError("invalid desktop volume")
        with disk.open("rb") as image:
            if image.read(8)!=struct.pack("<Q",MAGIC):
                raise RuntimeError("missing desktop ledger header")
        if not marker.exists():
            marker.touch(exist_ok=False)
            fd=os.open(disk.parent,os.O_RDONLY)
            try:
                os.fsync(fd)
            finally:
                os.close(fd)
        yield disk
