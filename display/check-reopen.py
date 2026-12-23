"""Two Drawterm windows and new VMs, one saved desktop. Use a private collection."""
import os
from pathlib import Path
import sqlite3
import tempfile
import time

from terminal import HERE, desktop, session, verify_views


def enter(t, form, expected=None):
    t.enter(form)
    reply = t.text.rsplit(">> ", 2)[-2].split("\n", 1)[1].strip()
    if "error:" in reply or (expected is not None and reply!=expected):
        raise AssertionError(t.text[-1000:])
    return reply


def show(t, previous=None):
    enter(t, "(. (c.start :utc) :status)", '"started"')
    enter(t, "(. (c.display :utc) :status)", '"unfunded"')
    enter(t, "(c.get :station :utc)", "nil")
    if previous:
        enter(t, f"(. (c.refuel :utc :time 50 {previous} 1) :status)", '"duplicate"')
        enter(t, "(. (c.display :utc) :status)", '"unfunded"')
    enter(t, "(global fuel (c.refuel :utc :time 50))")
    enter(t, "fuel.status", '"funded"')
    ref = enter(t, "fuel.ref")
    assert ref.startswith('"job-') and ref!=previous
    limit = time.monotonic()+8
    while set(t.surfaces)!={"watch","lab","sky"} and time.monotonic()<limit:
        t.step(0.1)
    verify_views(t, ("watch","lab","sky"))
    mark = 4*(10*384+170)
    assert t.display.frames[3][mark:mark+4]==bytes.fromhex("50b6ffff")
    return ref


def balance(root):
    with sqlite3.connect(root/"sponsors.sqlite") as db:
        rows = db.execute("SELECT sponsor,funded_ns,held_ns,spent_ns,forfeited_ns,available_ns "
                          "FROM balances").fetchall()
        spent = {}
        for payer,funded,held,charged,lost,available in rows:
            assert funded==500_000_000 and held==lost==0 and available+charged==funded, rows
            spent[payer] = charged
        assert set(spent)=={"time","desktop","physics"}
        return spent["time"]


def test(tmp):
    root = tmp/"desktop"
    with session(root, True) as t:
        desktop(t, False)
        try:
            with session(root, True):
                raise AssertionError("two guests sharing the same live ledger")
        except SystemExit as e:
            assert "already open" in str(e)
        for form in ('(c.fork :timepiece :zulu)', '(c.build :zulu "display/utc.adb")',
                     '(global body (c.text :zulu :source))',
                     '(global edited (string.gsub body "91DDFF" "FFB650"))',
                     '(c.text :zulu :source edited)', '(c.build :zulu)', '(c.compact :zulu)',
                     '(c.surface :sky)', '(c.fork-actor :clock :utc)',
                     '(c.bind :utc :program :zulu)', '(c.bind :utc :input :unix-time)',
                     '(c.bind :utc :surface :sky)'):
            enter(t, form)
        first = show(t)
        old = t.display.boot
        generation = t.display.generation[3]+1
        image = enter(t, "(c.get :zulu :elf-aarch64)")
        enter(t, "(c.fork :zulu :unfinished)")
        enter(t, '(c.text :unfinished :source "unfinished edit")')
        enter(t, "(c.remove :ns_user :compiler)")
        t.key("\x04")
    spent = balance(root)
    # Any attempt to run the cross compiler on the second launch is a
    # failure, even if a fallback could still display the saved picture.
    os.environ["KEEL_TOOLS"] = str(tmp/"absent")
    os.environ["PATH"] = str(tmp)+os.pathsep+os.environ["PATH"]
    guard = tmp/"aarch64-elf-gcc"
    guard.write_text('#!/bin/sh\ntouch "$0.called"\nexit 1\n')
    guard.chmod(0o700)
    journals = {f:f.read_bytes() for f in root.glob("*/space.log")}
    with session(root, True) as t:
        desktop(t, False)
        assert t.display.boot!=old and "utc" not in t.display.actors
        enter(t, "(c.resolve :user :compiler)", "nil")
        enter(t, "(c.text :unfinished :source)", '"unfinished edit"')
        enter(t, "(c.get :zulu :elf-aarch64)", image)
        enter(t, "(. (c.info :zulu) :parent)", '"timepiece"')
        enter(t, "(c.get :outputs :utc)", "nil")
        enter(t, "(. (c.balance :time) :available)", str(450_000_000-spent))
        show(t, first)
        enter(t, "(. (c.balance :time) :available)", str(400_000_000-spent))
        enter(t, f'(c.kill {{:actor :utc :boot "{old}" :generation {generation}}})', '"stale"')
        enter(t, "(. (c.display :utc) :status)", '"active"')
        assert all(f.read_bytes()==data for f,data in journals.items())
        assert not (tmp/"aarch64-elf-gcc.called").exists()
        print("PASS saved source, fork, namespace, ELF and amber Drawterm pixels without compiler")
    assert balance(root)>spent
    with sqlite3.connect(root/"sponsors.sqlite") as db:
        receipts = db.execute("SELECT boot,chunk FROM network_grants JOIN attempts ON attempt=id "
                              "JOIN programs USING(space) WHERE actor='utc'").fetchall()
        assert len(receipts)==2 and receipts[0][0]!=receipts[1][0]
        assert receipts[0][1]==receipts[1][1]==(root/("."+image.strip('"'))).read_bytes()
    print("PASS distinct guest boots, no replayed grant, stale handle refused, all holds settled")


if __name__=="__main__":
    os.chdir(HERE.parent)
    with tempfile.TemporaryDirectory(dir="/tmp") as folder:
        test(Path(folder))
