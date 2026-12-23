# SQLite inside Keel

The Fennel prompt sends SQL to a native guest. Two isolated AArch64 actors run SQLite 3.55.0. One executes your SQL. The other owns this guest's sponsor ledger. The Mac relays commands and supplies the raw disk. This guest never opens the Mac's `sponsors.sqlite`.

For [structured state](../REVIEW.md#what-survives-and-where) start with Space operations. The raw SQL examples below exercise the engine and its recovery path. [Remote CPU reservations](../BUDGETS.md#one-job-on-another-machine) use typed operations on the private ledger.

## Who pays for the first lookup?

The machine owner gives the [ledger](book.c) and the [VirtIO driver](hub.adb) **250 ms each per boot**. Keel meters both. Neither runs while waiting for requests. They can process deposits, reservations and settlements with both application grants empty. The driver also pays the physical cost of ordinary device transfers from its allowance. The reserve is finite. If either machine grant runs dry, reboot to restore it. An interrupted settlement can leave credit held. [Reproduce exhaustion and recovery](../REVIEW.md#what-if-the-bookkeeper-stops) in a disposable guest.

The application sponsor pays for the query engine and the [block front end](front.adb) separately. A trusted [user-mode issuer](issuer.inc) waits for the ledger to commit a hold before asking Keel to renew an empty continuation. A deposit or grant reference belongs to one payer. Reusing it cannot issue a second grant. A kernel exhaustion sample settles spent time on the next ledger operation. On close the issuer retires both application actors and has the ledger settle their final receipts before retiring the machine actors.

The owner can make deposits or [delegate specific ledger rights](../BUDGETS.md#give-a-clerk-spending-rights). SQL text has no account authority. Both engines share read-only code but use separate writable memory, connections and disk regions. The driver derives the region from the channel. Even an uncommitted application write cannot lock the account database.

## Try it

After [toolchain setup](../README.md#reproduce-on-apple-silicon), run `./sql/build.sh` once. The [build](build.sh) checks the downloaded [SQLite amalgamation](https://www.sqlite.org/download.html) and LLVM compiler-rt archives against pinned digests. It needs Clang with AArch64 soft-float support. We tested Apple Clang 21.

Start `./spaces/repl.sh --fresh` for a disposable collection, or `./spaces/repl.sh` to keep using your usual collection. Open the SQL guest and give the driver and SQLite 100 ms of CPU time each. The owner console can open one disk guest at a time. Use `:tcg` in place of `:hvf` for emulation.

Use `(cadet.sql.open :hvf 10)` to boot ten CPUs. Omitting the count uses [the native default](../README.md#choose-a-cpu-count), `CADET_CPUS` or four. The boot reply includes `:cpus`.

```fennel
(cadet.sql.open :hvf)
(cadet.bind-ledger :user :sql)
(cadet.resolve :user :ledger)
(cadet.sql.status)
(cadet.deposit :compute 100 :first)
(cadet.deposit :storage 100 :first)
(cadet.refuel :sqlite :compute 100 :work)
(cadet.refuel :driver :storage 100 :io)
(cadet.balance :compute)
(cadet.sql.exec "SELECT sqlite_version(), 6 * 7")
(cadet.sql.exec "CREATE TABLE invoice(id INTEGER PRIMARY KEY, total INTEGER)")
(cadet.sql.exec "INSERT INTO invoice VALUES(7,42)")
```

Here `:compute` is the payer's name, `100` means 100 milliseconds of CPU time, and `:first` identifies a deposit for that payer. A retry with the same amount returns `:duplicate`. The two accounts can each use `:first`. `refuel` reserves credit for an actor, using a separate grant reference. Read balances in nanoseconds.

The prompt remembers its ledger binding after a restart. While `:sql` is selected, closing the SQL guest makes that ledger unavailable. Run `(cadet.bind-ledger :user :host)` to select the Mac. The original `cadet.sql.deposit`, `cadet.sql.balance` and `cadet.sql.refuel` remain explicit owner commands.

An explicit transaction stays open between calls. Force SQLite to write dirty pages while keeping the option to undo them. Inspect `:transaction`, `:journal_bytes` and the cumulative block operation counts. The connection sees 99 until you roll back.

```fennel
(cadet.sql.exec "BEGIN IMMEDIATE; UPDATE invoice SET total=99 WHERE id=7")
(cadet.sql.flush)
(. (cadet.sql.exec "SELECT total FROM invoice") :text)
(cadet.sql.exec "ROLLBACK")
(cadet.sql.close)
```

Boot again in the **same collection** with a new funding reference. Expect 42 and `ok`. The path returned by `open` is the entire volume, including recovery data. The usual location is `.cadet/sqlite.raw`. The first MiB holds application data and the second holds accounts. An existing 1 MiB Cadet SQL disk grows on first open, preserving the original bytes. The guest starts with independent accounts. There is no transfer of balances from other profiles.

```fennel
(cadet.sql.open :hvf)
(cadet.balance :compute)
(cadet.sql.fund :second)
(. (cadet.sql.exec "SELECT total FROM invoice; PRAGMA integrity_check") :text)
(cadet.sql.close)
(cadet.bind-ledger :user :host)
```

The `fund` shortcut deposits and grants 100 ms each from `:sql-sqlite` and `:sql-driver`. Use a fresh reference on each boot. The `:machine_us` field in `status` shows the hub and ledger allowances. The `:remaining_us` field covers application work. Account balances are in nanoseconds.

A `:pending` request retains its place. Inspect `(cadet.sql.status)`. If `:sqlite` reached zero, try `(cadet.sql.deposit :compute 50 :more)` and `(cadet.sql.refuel :sqlite :compute 50 :resume)`. Use `:driver` if that actor ran out. Call `(cadet.sql.collect)` to get the original reply. A second request gets `:busy`. Only one request can be outstanding.

## Terminate just the query actor

Run `(cadet.kill :sqlite)` to retire the query actor for the rest of this boot. Pending SQL is abandoned. The guest ledger remains available through `cadet.sql.balance`. It settles the final query receipt once and keeps the driver's grant until shutdown. A second kill returns `:retired`. New SQL and grant requests also return `:retired`.

Run `(cadet.sql.close)`, open again and use a fresh funding reference. The next connection rolls back uncommitted disk changes. Work that already committed survives. If a reply was lost, inspect the result before resubmitting a write.

## Kill a guest mid-transaction

Run `python3 -Bu sql/check.py hvf` or `python3 -Bu sql/check.py tcg`. The [test](check.py) creates temporary collections. Each reboot receives only the raw disk bytes.

| When the test sends SIGKILL to QEMU | What the next guest must see |
|---|---|
| After changing an invoice and 80 line items, spilling pages and calling `sqlite3_db_cacheflush`, before commit | The original invoice and all original costs, summing to 3,240 |
| After the next transaction acknowledges `COMMIT` | The new invoice |

The harness checks the uncommitted value in the main file and the original value in a live rollback journal **before** killing QEMU. On first access SQLite replays that journal. Both reboots must pass `PRAGMA integrity_check`. The two warnings about outstanding grants are expected. Without retirement receipts, both grants stay held across reboots. The test checks that replay cannot activate them. A lost reply during commit would require checking the result before retrying a write.

## Boundary and limits

- The [Cadet VFS](vfs.c) implements [SQLite's rollback protocol](https://www.sqlite.org/atomiccommit.html) with `DELETE` and `synchronous=FULL`. Each half of each 1 MiB region has one 512-byte length sector and 1,023 payload sectors. Sync flushes data before publishing length. Deleting the journal clears its header and flushes again. The [driver](../disk/virtblk.adb) alone owns the device, interrupt and DMA buffers. Each database actor can address only its own region.
- The experiment assumes one trusted owner. No WAL, additional databases, shared writers or extension loading. Temporary tables use RAM. SQL and the tab-separated text reply each have a 1,024-byte limit. Use `hex()` for binary values. A reply error can follow completed statements in a batch.
- SQLite and the VFS are freestanding C. The [boot profile](../net/platform.c) gives the actors a shared 2 MiB RX region and each a private 2 MiB RW region with a 1.5 MiB heap. QEMU preloads the large ELF. Keel's ordinary actor loader loads the [small entry](start.S) containing its build digest. Changing the engine requires rebooting this profile. The digest identifies the build and the host boot files are trusted. Software arithmetic avoids extra kernel register state.
- These tests cover abrupt guest process death with the host still running. They assume working flushes and complete sector writes. They do not establish physical power-loss safety or formally verify the VFS.
