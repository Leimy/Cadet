"""Offline first install under the exclusive volume lock. Never replay a journal here."""
import os
from pathlib import Path
import sqlite3
import struct
import tempfile

from volume import MAGIC, SIZE

LIVE = Path("build/display/live")
NET = Path("build/net/initial")
VERSION = 1


def journal(name, fields):
    result = bytearray(f"CadetSpace1 {name}\n".encode())
    for n, (key, value) in enumerate(fields.items(), 1):
        row = f"publish 1 v2 install-{n} Create {key} 1 {value}".encode()
        result.extend(f"{n:08} {len(row):03} ".encode()+row+b"\n")
    return result


def populate(db, preview):
    db.execute("PRAGMA page_size=1024")
    db.execute("CREATE TABLE IF NOT EXISTS items(name TEXT PRIMARY KEY,rev INTEGER NOT NULL,"
               "data BLOB NOT NULL,origin BLOB) WITHOUT ROWID")
    existing = {row[0] for row in db.execute("SELECT name FROM items")}

    def insert(name, data):
        if name in existing or not 0 < len(data) <= 65536:
            raise ValueError(f"cannot install desktop item {name} without a collision or size error")
        db.execute("INSERT INTO items VALUES(?,1,?,NULL)", (name, data))

    def default(name, **fields):
        if name not in existing:
            insert(name, journal(name, {k:str(v)+"|" for k,v in fields.items()}))

    # These five immutable IDs are reserved for the issuer's system roles.
    plan = {}
    for slot, role in enumerate(("display", "clock", "simulation", "extra", "nic", "ipv4", "udp", "application")):
        if slot in (1,2):
            plan[role] = role
        elif slot == 3:
            # Migrate the saved UTC example once. Never rediscover a removed entry.
            if {"ns_utc","zulu"} <= existing:
                plan[role] = "utc"
        else:
            file = LIVE/"display.elf" if not slot else NET/f"client-{'service' if slot==7 else role}.elf"
            image = f"elf-Sys00{slot}"
            insert("."+image, file.read_bytes())
            plan[role] = "boot-"+role
            insert(plan[role], journal(plan[role], {"arch":"aarch64|","elf-aarch64":image+"|"}))
    insert("desktop-boot", journal("desktop-boot", {k:v+"|" for k,v in plan.items()}))

    for i, actor, program, unit, source, surface in (
            (1,"clock","timepiece","timepiece","local-time","watch"),
            (2,"simulation","drawing","particles","gravity","lab")):
        if program not in existing:
            custom = preview if i==2 else None
            image, body = f"elf-App00{i}", f"txt-App00{i}"
            insert("."+image, (custom/"actor.elf" if custom else LIVE/f"{actor}.elf").read_bytes())
            insert("."+body, (custom/"2.adb" if custom else LIVE/f"{actor}.source").read_bytes())
            if custom:
                unit = (custom/"2.unit").read_text()
            fields = {"arch":"aarch64|", "unit":unit+"|", "source":body+"|"}
            version = "0-0"
            if custom and (custom/"2.ads").exists():
                insert(".txt-Spec02", (custom/"2.ads").read_bytes())
                fields["interface"] = "txt-Spec02|"
                version = "1-4"
            fields["elf-aarch64"] = f"{image}|arch=1-1,interface={version},source=1-3,unit=1-2"
            insert(program, journal(program,fields))
        default(surface, kind="draw-v1")
        default("ns_"+actor, program=program, input=source, surface=surface)
    default("ns_user", work="main", ledger="ledger_desktop_owner", compiler="gnat")
    db.execute(f"PRAGMA user_version={VERSION}")


def provision(disk, preview=None):
    # user_version is part of the SQLite header. A formatted disk needs
    # neither host SQLite nor any loose ELF, even after a guest crash.
    with disk.open("rb") as f:
        magic, size, inverse = struct.unpack("<QQQ", f.read(24))
        if magic!=MAGIC or size>SIZE//2-512 or size+inverse!=2**64-1:
            raise ValueError("invalid collection header")
        f.seek(512+60)
        version, = struct.unpack(">I", f.read(4))
        if version==VERSION:
            return
        f.seek(SIZE//2)
        if version or any(f.read(512)):
            raise ValueError("expected a clean version-zero collection for the desktop upgrade")
        f.seek(512)
        original = f.read(size)
    with tempfile.TemporaryDirectory(dir=disk.parent) as tmp:
        copy = Path(tmp)/"install.db"
        copy.write_bytes(original)
        db = sqlite3.connect(copy)
        try:
            if db.execute("PRAGMA quick_check").fetchall()!=[("ok",)]:
                raise ValueError("damaged collection")
            populate(db, preview)
            db.commit()
        finally:
            db.close()
        data = copy.read_bytes()
        if len(data)>SIZE//2-512:
            raise ValueError("insufficient space for desktop programs")
        new = Path(tmp)/"install.raw"
        with new.open("wb") as f:
            f.truncate(SIZE)
            f.write(struct.pack("<QQQ", MAGIC, len(data), 2**64-1-len(data)))
            f.seek(512)
            f.write(data)
            f.flush()
            os.fsync(f.fileno())
        os.replace(new,disk)
        fd = os.open(disk.parent,os.O_RDONLY)
        try:
            os.fsync(fd)
        finally:
            os.close(fd)


if __name__=="__main__":
    # Build dependency probe only. The actual mount repeats validation
    # under the exclusive lock before using any persistent state.
    import argparse
    import re
    parser = argparse.ArgumentParser(add_help=False, allow_abbrev=False)
    parser.add_argument("--desk")
    args, _ = parser.parse_known_args()
    path = Path(".cadet-live/spaces.raw")
    if args.desk is not None:
        if not re.fullmatch("[a-z][a-z0-9-]{0,39}", args.desk):
            raise SystemExit(1)
        path = Path(".cadet-desktops") / args.desk / "spaces.raw"
    if not path.is_file():
        raise SystemExit(1)
    with path.open("rb") as f:
        f.seek(512+60)
        raise SystemExit(0 if f.read(4)==struct.pack(">I",VERSION) else 1)
