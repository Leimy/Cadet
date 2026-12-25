# SQLite inside Keel

## The resident Station

The [Station program](../net/space-service.c) runs SQLite 3.55.0 in the same SPARK-kernel guest that receives UDP. Its `open_space` calls `sqlite3_open_v2` with the Cadet VFS, runs `quick_check` and recovers the Space identity and highest revision, including deletions. Reads and commits use prepared statements. Network clients can propose key changes and read pages. They cannot submit SQL or choose disk addresses.

**Where the data lives.** QEMU presents `~/.cadet-station/shared.raw` as a second VirtIO PCI device. The [VFS](vfs.c) reserves half of the 1 MiB image for the main database and half for its rollback journal. Each half has a 512-byte header, leaving 511.5 KiB of file capacity. The actor uses `synchronous=FULL` and `journal_mode=DELETE`. It replies after commit. Unavailable storage or a full volume cannot produce a `stored` receipt.

**Who pays.** The Station's application actor holds both the database and its dedicated [SPARK driver](../disk/virtblk.adb) in one address space. Its `:service` sponsor pays for both, including polling for completion during an active transfer. There is no idle disk poll. The NIC has separate mappings and its own interrupt. The Mac runs the management REPL.

**Who pays the bookkeeper?** A fifth actor in the same guest opens a second SQLite connection on its own VirtIO device, backed by `~/.cadet-station/sponsors.raw`. It has a private address space, DMA pool, queue and copy of the VFS. The [EL0 issuer](../net/initial/network.adb) gives it 1 ms to start. If it exhausts that credit, the issuer can supply one 250 ms recovery grant during a boot, owner refill or shutdown operation. Unused recovery time carries to the next operation in this boot. The issuer resumes the same execution. If that grant also runs out before a receipt, the operation fails closed. This finite allowance comes from the trusted boot policy, outside the accounts the bookkeeper maintains. Packets cannot request it. Reading status uses the last published ledger report.

**What survives a crash?** The [bookkeeper](../net/station-book.c) commits the [SPARK accounting decision](../net/station_grants.adb) before the issuer gives any actor time. Four rows store cumulative totals and attempt numbers. A clean stop settles actual usage and returns the unused part. The next boot uses returned credit first. If the guest dies without a receipt, the next boot moves the entire outstanding hold to `forfeited` before issuing a fresh grant in the same transaction. This can cost up to 250 ms per actor even if it never ran. It prevents uncertain time from being spent again. The two databases commit independently.

Run `python3 -Bu net/check-book.py` to starve all four packet actors, fund the interface, queue a UDP request, fund the application and kill a disposable VM before retirement. The test reboots twice and checks both crash accounting and clean refunds.

**Upgrade and recovery.** Follow [the Station startup instructions](../net/PAIR.md#keep-a-station-running). On first upgrade, [provisioning](../net/shared.py) copies a closed, compatible `shared.sqlite` into the main extent and keeps the original untouched. Sidecar journals and oversized files stop the import. `shared.provisioned` prevents a missing disk from silently reverting to an obsolete copy. Back up both raw images while the Station is stopped. The first upgrade starts fresh sponsor totals. Earlier per-boot Mac ledgers remain historical records. The `sponsors.provisioned` marker prevents silent replacement of a missing ledger. The old file will not receive future changes.

Use `python3 -Bu net/stationctl.py status stud1.local` to compare the guest boot, SQLite version, Space ID, cursor and VFS read, write and flush counts. Run `python3 -Bu net/check-shared.py --legacy` for a disposable migration and reboot. The optional `python3 -Bu net/check-shared.py stud1.local --reboot` **restarts an idle remote receiver** from the local build while the test clients are disconnected. It leaves deletion markers for its generated keys.

## The separate SQL and ledger demonstration

The Fennel prompt sends SQL to a native guest. Two isolated AArch64 actors run SQLite 3.55.0. One executes your SQL. The other owns this guest's sponsor ledger. The Mac relays commands and supplies the raw disk. This guest never opens the Mac's `sponsors.sqlite`.

For [structured state](../REVIEW.md#what-survives-and-where) start with Space operations. The raw SQL examples below exercise the engine and its recovery path. [Remote CPU reservations](../BUDGETS.md#one-job-on-another-machine) use typed operations on the private ledger.

## Where does SQLite run?

Follow the call in [engine.c](engine.c). On each actor's first request, `sql_main` calls `connect`. It uses SQLite's open routine that takes a VFS name.

```c
sqlite3_open_v2("main.db",&db,SQLITE_OPEN_READWRITE|SQLITE_OPEN_CREATE,"cadet")
```

1. [The build](build.sh) compiles upstream `build/sql/sqlite-amalgamation-3550000/sqlite3.c` for `aarch64-none-elf` and links it into `build/sql/engine.elf`. The two actors share this code and have private heaps.
2. [The Cadet VFS](vfs.c) implements the SQLite file API for the database and rollback journal. It translates reads, writes and flushes into messages. The [application front end](front.adb) and private bookkeeper use separate channels to the [SPARK hub](hub.adb).
3. The hub selects the disk region by channel. The [VirtIO block driver](../disk/virtblk.adb) talks to the virtual device. QEMU backs the device with `sqlite.raw` on the Mac.

The SQL guest uses [the clerk and network kernel](../kernel/README.md#clerk-network-and-storage-kernel). The Mac has an independent [SQLite connection](../storage/server.c) for hosted work. Opening the guest leaves the prompt's ledger selection unchanged. `(c.bind-ledger :user :sql)` routes ordinary account commands to the guest. Drawterm uses a [separate SQLite actor](../display/README.md#who-pays-the-bookkeeper) inside the desktop guest.

## Who pays for the first lookup?

The machine owner gives the [ledger](book.c) and the [VirtIO driver](hub.adb) **250 ms each per boot**. Keel meters both. Neither runs while waiting for requests. They can process deposits, reservations and settlements with both application grants empty. The driver also pays the physical cost of ordinary device transfers from its allowance. These grants last one boot. If either runs dry, reboot to restore service. The [automatic service windows](../BUDGETS.md#who-pays-on-the-live-desktop) apply to the desktop's schedulers and serial actor. An interrupted settlement can leave credit held. [Reproduce exhaustion and recovery](../REVIEW.md#what-if-the-bookkeeper-stops) in a disposable guest.

The application sponsor pays for the query engine and the [block front end](front.adb) separately. A trusted [user-mode issuer](issuer.inc) waits for the ledger to commit a hold before asking Keel to renew an empty continuation. A grant reference identifies one request for a payer within a ledger epoch. Deposit IDs use the same epoch and have their own set of names. A kernel exhaustion sample settles spent time on the next ledger operation. On close the issuer retires both application actors and has the ledger settle their final receipts before retiring the machine actors.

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

Here `:compute` is the payer's name, `100` means 100 milliseconds of CPU time, and `:first` identifies a deposit for that payer. A retry with the same amount in the same generation returns `:duplicate`. The two accounts can each use `:first`. `refuel` reserves credit for an actor, using a separate grant reference. Read balances in nanoseconds.

The prompt remembers its ledger binding after a restart. While `:sql` is selected, closing the SQL guest makes that ledger unavailable. Run `(cadet.bind-ledger :user :host)` to select the Mac in the standalone REPL. In Drawterm use `(c.bind-ledger :user :desktop)` to return to the desktop guest. The original `cadet.sql.deposit`, `cadet.sql.balance` and `cadet.sql.refuel` remain explicit owner commands.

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

## One grant, one recipient

Start a fresh session with `./spaces/repl.sh --fresh` after running `./sql/build.sh`. A grant holds a fixed amount from one sponsor. Its holder can choose either application actor once, or return it unused with `cadet.surrender`. Handing the grant to a hosted callback gives it no right to make another reservation.

```fennel
(cadet.sql.open :hvf)
(cadet.bind-ledger :user :sql)
(cadet.deposit :compute 50 :initial)
(cadet.deposit :io 50 :initial)
(cadet.refuel :driver :io 50 :disk)
(global e (cadet.ledger-epoch :compute))
(global g (cadet.reserve :compute 50 :second e))
(cadet.balance :compute)
(cadet.give :sqlite g)
(cadet.give :sqlite g)
(cadet.give :driver g)
(cadet.sql.exec "SELECT 6 * 7")
(cadet.sql.close)
```

The reservation moves 50,000,000 ns from available to held. The first transfer returns `funded`. The next two return `duplicate` and `consumed`. Only SQLite gets those 50 ms. Its query returns 42. Closing settles the actual usage and returns the remainder. The hidden ticket belongs to this ledger even if the owner changes bindings. Copying printed fields grants no rights. Losing the handle leaves the hold in place. A matching `reserve` recovers an open ticket.

Reopen in the same session to compact the settled receipts.

```fennel
(cadet.sql.open :hvf)
(cadet.balance :compute)
(cadet.compact-ledger :compute e)
(cadet.refuel :sqlite :compute 1 :second)
(cadet.give :sqlite g)
(cadet.refuel :sqlite :compute 1 :second e)
(cadet.sql.close)
```

Compaction returns `busy` while this payer has an open local grant. Otherwise it folds settled local charges and the sum of deposits into separate opening totals and advances the epoch atomically. Remote loans survive unchanged. A new request may reuse `:second`. Both old requests return `stale`. **For a retry, send the original epoch.** Omitting it for a grant selects the current epoch. Omitting it for a deposit always selects generation 1.

The guest [ledger Space](../BUDGETS.md#reuse-a-deposit-name) is the private database on `sqlite.raw`. Read `(c.get :ledger :compute)` for its generation and balance in one request. After compaction to generation 2, `(c.deposit :compute 50 :initial 2)` adds new credit. The earlier `(c.deposit :compute 50 :initial)` now returns `stale` with outcome `committed`. Use `(c.receipt :compute 50 :initial 1)` to [check a lost reply](../BUDGETS.md#did-my-deposit-go-through) without issuing a deposit. The guest saves the old names, amounts and completeness marker inside the compaction transaction. A lookup uses the private bookkeeper's allowance and leaves application grants alone. The [SPARK ledger entry point](receipt_actor.adb) receives the original generation and the depositor identity from the trusted console via the guest issuer. It registers the request in the private ledger before handing it to the existing [bookkeeper](book.c). The credit transaction rechecks the generation with the [SPARK policy](../storage/grants.adb). If compaction wins between the two transactions, the request stays stale and the depositor can verify the negative outcome.

[Receipt acknowledgements](../BUDGETS.md#when-can-we-reclaim-a-receipt) run on the ledger actor. Compaction and the last acknowledgement each check whether the complete generation can be deleted inside their own SQLite transaction. This uses the existing bookkeeper budget and requires no periodic scan, kernel timer or extra actor.

## A crash between commit and delivery

The [SPARK policy](../storage/grants.adb) is compiled into the guest's SQLite actor. The [SQLite adapter](affine.inc) commits the recipient and hold before the [EL0 issuer](issuer.inc) can claim them. Only a second committed transaction for that same attempt authorizes one `K_RENEW`. The Mac console supplies a random ticket candidate. The guest ledger decides which ticket is valid and stores it on the block device. Keel uses its existing renewal operation.

| Last durable evidence | What a rebooted guest can do |
|---|---|
| Reserved, no recipient | Recover the original ticket with the same `reserve` arguments. Give it once or surrender it. |
| Prepared for one recipient | The issuer has yet to claim the grant. Repeat `reserve` to recover the pinned ticket, then `give` to that same recipient. For `refuel` repeat the original call with its epoch. No new debit occurs. |
| Claimed, no final receipt | The actor might have run. The retry reports `:delivery "uncertain"`. The allowance stays held and blocks compaction. This prototype cannot safely reissue or refund it. |
| Settled | The receipt contains the charge. An exact retry cannot fund the actor again. |

The claim and Keel's renewal happen in different systems. Even a crash one instruction before renewal can leave an uncertain hold. The ledger chooses at-most-once delivery. Repeating an application SQL write is a separate decision. This guarantee assumes one authoritative disk history. Booting independent copies of an old disk can duplicate spending rights.

Run `python3 -Bu sql/check-grants.py hvf` or substitute `tcg`. The [harness](check-grants.py) builds a separate test issuer that stops delivery after each commit, checks that the recipient still has zero credit, then kills QEMU. Only `sqlite.raw` crosses into the next collection. Three shutdown warnings are expected. The [Fennel assertions](grants.fnl) cover recovery, a live query, duplicate claims, stale epochs, compaction, remote loans and the uncertain hold. `./storage/prove.sh` checks the SPARK decisions. The SQLite transactions and device behavior are tested separately.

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
