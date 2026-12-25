"""Test support. Query a copy only after the guest has released the disk."""
from contextlib import contextmanager
import fcntl
from pathlib import Path
import sqlite3
import struct
import tempfile
from volume import MAGIC, SIZE


@contextmanager
def snapshot(legacy):
    with legacy.with_suffix(".lock").open("a") as lock, tempfile.TemporaryDirectory() as tmp:
        fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
        image=legacy.with_suffix(".raw").read_bytes()
        magic,size,inverse=struct.unpack_from("<QQQ",image)
        assert magic==MAGIC and size+inverse==2**64-1 and 0<size<=SIZE//2-512
        assert not any(image[SIZE//2:SIZE//2+512]),"unrecovered journal"
        copy=Path(tmp)/"snapshot"
        copy.write_bytes(image[512:512+size])
        db=sqlite3.connect(copy.as_uri()+"?mode=ro&immutable=1",uri=True)
        try:
            assert db.execute("PRAGMA quick_check").fetchall()==[("ok",)]
            assert not db.execute("PRAGMA foreign_key_check").fetchall()
            yield db
        finally:
            db.close()


def totals(d, payer):
    fields=dict(item.split("=") for item in d.book(7,payer).split() if "=" in item)
    return {k:int(v) for k,v in fields.items()}
