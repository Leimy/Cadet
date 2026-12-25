"""Reopen a saved desktop and recover a paused compositor. Use a private collection."""
import os
import shutil
from pathlib import Path
from hashlib import sha256
from inspect_ledger import snapshot
from live import guest
import tempfile
import time

from terminal import HERE, desktop, session, verify_views


def enter(t, form, expected=None):
    t.enter(form)
    reply = t.text.rsplit(">> ", 2)[-2].split("\n", 1)[1].strip()
    if "error:" in reply or (expected is not None and reply!=expected):
        raise AssertionError(t.text[-1000:])
    return reply


def click(t, button):
    panel = t.funding
    assert button in panel.buttons, (button, panel.buttons, panel.message)
    x,y,w,h = panel.buttons[button]
    for held in (1,1,0):
        event = f"m{t.desk.x+x+w//2} {t.desk.y+y+h//2} {held} 0".encode()
        if t.mouse(event):
            t.paint()
    wait_panel(t)


def wait_panel(t):
    limit = time.monotonic()+8
    while t.funding.pending and time.monotonic()<limit:
        t.step(0.1)
    assert not t.funding.pending, (t.funding.pending, t.text[-500:])


def show(t, previous=None):
    # The Mac must neither look up bindings nor download the ELF during start.
    from unittest.mock import patch
    with patch.object(t.display, "collection", side_effect=AssertionError("host collection read")):
        enter(t, "(global launched (c.start :utc))")
        enter(t, "launched.status", '"started"')
        enter(t, "launched.program", '"zulu"')
        enter(t, "launched.surface", '"sky"')
        enter(t, "launched.input", '"unix-time"')
        if previous:
            enter(t, "(c.kill :utc)", '"retired"')
            enter(t, "(. (c.restart :utc) :status)", '"restarted"')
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


def balance(root, desktop_ms=500):
    with snapshot(root/"sponsors.sqlite") as db:
        rows = db.execute("SELECT sponsor,funded_ns,held_ns,spent_ns,forfeited_ns,available_ns "
                          "FROM balances").fetchall()
        spent = {}
        for payer,funded,held,charged,lost,available in rows:
            assert funded==(desktop_ms if payer=="desktop" else 500)*1_000_000, rows
            assert held==lost==0 and available+charged==funded, rows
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
    # The next automatic :initial must remain a generation-one request.
    with guest(root/"sponsors.sqlite") as owner:
        assert owner.control("compact desktop e1").startswith("compacted ")
    # Any attempt to run the cross compiler on the second launch is a
    # failure, even if a fallback could still display the saved picture.
    os.environ["KEEL_TOOLS"] = str(tmp/"absent")
    os.environ["PATH"] = str(tmp)+os.pathsep+os.environ["PATH"]
    guard = tmp/"aarch64-elf-gcc"
    guard.write_text('#!/bin/sh\ntouch "$0.called"\nexit 1\n')
    guard.chmod(0o700)
    assert not list(root.glob("*/space.log")) and not list(root.glob(".elf-*")) and not list(root.glob(".txt-*"))
    # Give the new boot only the two raw disks, with no shell collection.
    source, root = root, tmp/"restored"
    root.mkdir()
    for name in ("sponsors.raw","spaces.raw"):
        shutil.copyfile(source/name,root/name)
    with snapshot(root/"spaces.db") as db:
        saved = db.execute("SELECT data FROM items WHERE name=?",("."+image.strip('"'),)).fetchone()[0]
        assert db.execute("SELECT origin FROM items WHERE name='ns_utc'").fetchone()[0].startswith(b"ns_clock\n")
    with session(root, True) as t:
        desktop(t, False)
        assert t.display.boot!=old and "utc" not in t.display.actors
        enter(t, "(. (c.get :ledger :desktop) :generation)", "2")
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
        for name in ("ns_utc","zulu"):
            enter(t,f"(. (c.where :{name}) :source)",'"guest"')
        assert not list(root.glob("*/space.log")) and not list(root.glob(".elf-*"))
        assert not (tmp/"aarch64-elf-gcc.called").exists()
        print("PASS saved source, fork, namespace, ELF and amber Drawterm pixels without compiler")
        # Suspend automatic desktop grants for one boot so we can give the
        # compositor a short grant and exhaust it without waiting hours.
        enter(t, "(c.bind-ledger :user :sql)")
    assert balance(root)>spent
    with snapshot(root/"sponsors.sqlite") as db:
        receipts = db.execute("SELECT boot,chunk FROM network_grants JOIN attempts ON attempt=id "
                              "JOIN programs USING(space) WHERE actor='utc'").fetchall()
        assert len(receipts)==2 and receipts[0][0]!=receipts[1][0]
        assert receipts[0][1]==receipts[1][1]==sha256(saved).digest()
    print("PASS distinct guest boots, no replayed grant, stale handle refused, all holds settled")
    paused_display(root)
    balance(root, desktop_ms=750)


def paused_display(root):
    with session(root, True) as t:
        desktop(t, False)
        d = t.display
        assert not any(d.remaining)
        click(t, "open")
        assert not t.funding.offer and "apply" not in t.funding.buttons
        click(t, "close")
        enter(t, "(c.bind-ledger :user :desktop)")
        # An old button must not deposit against a newly compacted account.
        click(t, "open")
        click(t, "deposit")
        before = t.funding.available
        assert t.funding.payer=="desktop"
        assert d.control("compact desktop e2").startswith("compacted ")
        click(t, "apply")
        assert "stale" in t.funding.message and t.funding.available==before, t.funding.message
        click(t, "close")
        print("PASS delayed Funding click refused after compaction")
        enter(t, "(. (c.refuel :display :desktop 1) :status)", '"funded"')
        enter(t, "(. (c.start :utc) :status)", '"started"')
        for actor in ("clock","utc"):
            enter(t, f"(. (c.refuel :{actor} :time 50) :status)", '"funded"')
        for i in range(10000):
            if d.state(0)=="exhausted":
                break
            d.tick(i)
        assert d.state(0)=="exhausted"
        stopped = d.sequences[:]
        # A boot client accepts a grant while the compositor is stopped.
        # A loaded client can report busy. Neither reply means frames can move.
        enter(t, "(global paid (c.refuel :simulation :time 50 :tag))")
        enter(t, "paid.status", '"funded"')
        enter(t, "paid.blocked-by", '"display"')
        enter(t, "(global busy (c.refuel :utc :time 50 :tag))")
        enter(t, "busy.status", '"busy"')
        enter(t, "busy.blocked-by", '"display"')
        enter(t, "(. (c.display :clock) :status)", '"paused"')
        enter(t, "(. (c.display :utc) :blocked-by)", '"display"')
        enter(t, "(. (c.balance :time) :held)", "150000000")
        assert "(c.refuel :display :desktop 250)" in enter(t, "(pcall c.get :station :simulation)")
        assert d.sequences==stopped
        banner = 4*(t.split+1)
        assert t.desk.last[banner:banner+4]==bytes.fromhex("203d85ff")
        t.desk.verify()
        # Hold the remaining whole milliseconds so the panel needs a deposit.
        enter(t, "(global one (c.reserve :desktop 250))")
        enter(t, "(global two (c.reserve :desktop (math.floor (/ (. (c.balance :desktop) :available) 1000000))))")
        t.enter("(+ 40", ".. ")
        t.replace(" 2)")
        before = t.text,t.line,t.pos
        click(t, "open-banner")
        panel = t.funding
        assert (panel.actor,panel.payer,panel.amount)==("display","desktop",250), panel.message
        assert panel.available<1_000_000 and "apply" not in panel.buttons
        original = panel.available
        click(t, "deposit")
        click(t, "250")
        click(t, "apply")
        assert panel.done and "apply" not in panel.buttons and panel.available==original+250_000_000
        assert d.state(0)=="exhausted" and d.sequences==stopped
        click(t, "grant")
        t.paint(save=True)
        t.desk.verify()
        click(t, "apply")
        assert panel.done and "apply" not in panel.buttons, panel.message
        click(t, "close")
        assert (t.text,t.line,t.pos)==before
        t.key("\r")
        t.wait_prompt()
        assert t.text.endswith("42\n>> ")
        enter(t, "(. (c.surrender one) :status)", '"returned"')
        enter(t, "(. (c.surrender two) :status)", '"returned"')
        limit = time.monotonic()+8
        while not all(a>b for a,b in zip(d.sequences,stopped)) and time.monotonic()<limit:
            t.step(0.1)
        assert all(a>b for a,b in zip(d.sequences,stopped))
        enter(t, "(. (c.refuel :utc :time 50 :tag) :status)", '"conflict"')
        enter(t, "(. (c.display :clock) :blocked-by)", "nil")
        enter(t, "(. (c.get :station :simulation) :actor)", '"simulation"')
        enter(t, "(. (c.balance :time) :held)", "150000000")
        verify_views(t, ("watch","lab","sky"))
        print("PASS display exhaustion explained, three surfaces and Station resumed on one grant")
        enter(t, "(c.kill :utc)")
        enter(t, "(. (c.start :utc) :status)", '"started"')
        click(t, "open")
        assert panel.actor=="utc" and panel.payer=="time"
        click(t, "close")
        enter(t, "(c.kill :utc)")
        enter(t, "(. (c.start :utc) :status)", '"started"')
        # Deliver the old selection after replacement, bypassing the UI guard.
        panel.send("grant")
        wait_panel(t)
        assert not panel.offer and "changed" in panel.message
        assert d.state(3)=="unfunded"
        click(t, "open")
        click(t, "prev")
        assert panel.payer=="physics"
        click(t, "10")
        click(t, "apply")
        assert panel.done and panel.held==10_000_000 and d.state(3)=="active"
        click(t, "row1")
        assert panel.payer=="time" and "apply" not in panel.buttons
        click(t, "next")
        assert panel.payer=="desktop"
        t.key("\x1b")
        assert not panel.open
        enter(t, "(. (c.display :utc) :sponsor)", '"physics"')
        print("PASS separate deposit and grant, preserved draft, account choice and loaded UTC client")


if __name__=="__main__":
    os.chdir(HERE.parent)
    with tempfile.TemporaryDirectory(dir="/tmp") as folder:
        test(Path(folder))
