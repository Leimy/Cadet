# SQLite inside Keel

The Fennel prompt sends SQL to a four-CPU guest. A resident AArch64 actor runs SQLite 3.55.0, owns one connection and asks the [SPARK block actor](../disk/driver.adb) to read, write and flush sectors. The Mac supplies the virtual disk and keeps the separate CPU sponsor ledger. Your SQL runs in the guest.

## Try it

After [toolchain setup](../README.md#reproduce-on-apple-silicon), run `./sql/build.sh` once. The [build](build.sh) checks the downloaded [SQLite amalgamation](https://www.sqlite.org/download.html) and LLVM compiler-rt archives against pinned digests. It needs Clang with AArch64 soft-float support. We tested Apple Clang 21.

Start `./spaces/repl.sh --fresh` for a disposable collection, or `./spaces/repl.sh` to keep using your usual collection. Open the SQL guest and give the driver and SQLite 100 ms of CPU time each. The owner console can open one disk guest at a time. Use `:tcg` in place of `:hvf` for emulation.

```fennel
(cadet.sql.open :hvf)
(cadet.sql.fund :first)
(cadet.sql.exec "SELECT sqlite_version(), 6 * 7")
(cadet.sql.exec "CREATE TABLE invoice(id INTEGER PRIMARY KEY, total INTEGER)")
(cadet.sql.exec "INSERT INTO invoice VALUES(7,42)")
```

An explicit transaction stays open between calls. Force SQLite to write dirty pages while keeping the option to undo them. Inspect `:transaction`, `:journal_bytes` and the cumulative block operation counts. The connection sees 99 until you roll back.

```fennel
(cadet.sql.exec "BEGIN IMMEDIATE; UPDATE invoice SET total=99 WHERE id=7")
(cadet.sql.flush)
(. (cadet.sql.exec "SELECT total FROM invoice") :text)
(cadet.sql.exec "ROLLBACK")
(cadet.sql.close)
```

Boot again in the **same collection** with a new funding reference. Expect 42 and `ok`. The path returned by `open` is the entire volume, including recovery data. The usual location is `.cadet/sqlite.raw`. It is separate from the program Space disk `programs.raw` and the Mac ledger `sponsors.sqlite`.

```fennel
(cadet.sql.open :hvf)
(cadet.sql.fund :second)
(. (cadet.sql.exec "SELECT total FROM invoice; PRAGMA integrity_check") :text)
(cadet.sql.close)
```

A `:pending` request retains its place. Inspect `(cadet.sql.status)`. If `:sqlite` reached zero, try `(cadet.deposit :compute 50 :more)` and `(cadet.sql.refuel :sqlite :compute 50 :resume)`. Use `:driver` if that actor ran out. Call `(cadet.sql.collect)` to get the original reply. A second request gets `:busy`. Only one request can be outstanding.

## Kill a guest mid-transaction

Run `python3 -Bu sql/check.py hvf` or `python3 -Bu sql/check.py tcg`. The [test](check.py) creates temporary collections. Each reboot receives only the raw disk bytes.

| When the test sends SIGKILL to QEMU | What the next guest must see |
|---|---|
| After changing an invoice and 80 line items, spilling pages and calling `sqlite3_db_cacheflush`, before commit | The original invoice and all original costs, summing to 3,240 |
| After the next transaction acknowledges `COMMIT` | The new invoice |

The harness checks the uncommitted value in the main file and the original value in a live rollback journal **before** killing QEMU. On first access SQLite replays that journal. Both reboots must pass `PRAGMA integrity_check`. The two warnings about outstanding grants are expected. Without retirement receipts, both grants stay held in that boot's temporary sponsor ledger. A lost reply during commit would require checking the result before retrying a write.

## Boundary and limits

- The [Cadet VFS](vfs.c) implements [SQLite's rollback protocol](https://www.sqlite.org/atomiccommit.html) with `DELETE` and `synchronous=FULL`. Each half of the 1 MiB volume has one 512-byte length sector and 1,023 payload sectors. Sync flushes data before publishing length. Deleting the journal clears its header and flushes again. The [driver](../disk/virtblk.adb) alone owns the device, interrupt and DMA buffers. The database actor has block authority over this whole dedicated volume.
- The experiment assumes one trusted owner. No WAL, additional databases, shared writers or extension loading. Temporary tables use RAM. SQL and the tab-separated text reply each have a 1,024-byte limit. Use `hex()` for binary values. A reply error can follow completed statements in a batch.
- SQLite and the VFS are freestanding C. The [boot profile](../net/platform.c) gives the actor a private 2 MiB RX region and 2 MiB RW region with a 1.5 MiB heap. QEMU preloads the large ELF. Keel's ordinary actor loader loads the [small entry](start.S) containing its build digest. Changing the engine requires rebooting this profile. The digest identifies the build and the host boot files are trusted. Software arithmetic avoids extra kernel register state.
- These tests cover abrupt guest process death with the host still running. They assume working flushes and complete sector writes. They do not establish physical power-loss safety or formally verify the VFS.
