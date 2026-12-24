# Boot twice, compute once

A four-CPU Keel guest asks a hosted storage server for a result. If the answer is missing, the server reserves CPU credit before handing out work. The guest runs the application under Keel's timer and returns a receipt containing the answer and time used. SQLite saves the receipt and charge together. If publication fails, a new guest can recover the answer without spending more of the sponsor's credit.

```text
Fennel REPL ── cadet.install ──► SQLite on the Mac
                                      ▲
                               storage server
                                      ▲
                          private Unix socket
                                      ▼
                         QEMU serial port (UART)
                                      ▼
               CPU 1 reads   CPU 2 authorizes the grant
               CPU 0 runs    CPU 3 publishes or confirms
```

This experiment uses SQLite **on the Mac**. The [live desktop](../display/README.md#reopen-a-saved-clock) also keeps its sponsor ledger on the Mac, in a separate collection. For SQLite running inside Keel, use the [guest SQL profile](../sql/README.md).

For an AArch64 ELF actor, follow [Recover a paid native clerk](NATIVE.md). The two storage guests use the same sponsor ledger. The example below runs a stored Fennel program.

The Mac compiles the saved Fennel source into stripped Lua 5.4 bytecode during installation. The guest contains a Lua interpreter and a storage client. Changing the application requires a new installation only. The guest requests the bytecode itself. No REPL has to be running during either boot.

## Run the experiment

From Keel with the [cross toolchain](../README.md#reproduce-on-apple-silicon), system SQLite development headers, the `sqlite3` command, QEMU and `timeout` available, run

```sh
./storage/build.sh
./storage/check.sh hvf
```

Use `tcg` in place of `hvf` for emulation. The check creates a disposable database, prints its location and starts a fresh server for each boot. Deliberate server kills test three crash points. The messages about signal 9 are expected. No saved REPL collection is opened.

## Try your own program

Start `./spaces/repl.sh --fresh`. A fresh session is useful for leaving personal Spaces alone. The following creates a fork called `shop` and installs it in SQLite.

```fennel
(cadet.fork :main :shop)
(cadet.put :shop :units 7)
(cadet.put :shop :rate 8)
(cadet.define :shop :total "(fn [s] (* (s.get :units) (s.get :rate)))")
(cadet.install :shop :billing 50 "build/storage/shop.sqlite")
(cadet.deposit :billing 100 :initial "build/storage/shop.sqlite")
(cadet.balance :billing "build/storage/shop.sqlite")
```

The **50 ms** in `install` caps one attempt. The **100 ms** in `deposit` funds the sponsor across all Spaces in this database. Neither installation nor reboot adds credit. The same sponsor can retry deposit `:initial` with the same amount safely. A different amount with that ID returns `:conflict` in Fennel. The standalone `store fund` command exits with an error. Use a fresh ID within each generation. The database survives even a `--fresh` session. After [compacting a sponsor](../BUDGETS.md#reuse-a-deposit-name), supply the new generation after the database path in Fennel, or append `--receipt 2` to `store fund` for generation 2. Omitting the generation always means 1. For a [lost reply](../BUDGETS.md#did-my-deposit-go-through), use `(c.receipt :billing 100 :initial "build/storage/shop.sqlite" 1)` or `build/storage/store receipt build/storage/shop.sqlite billing 100 initial 1`. Both check the exact original request.

After recording the result, pass that reply to `(c.ack reply)` on the hosted ledger. The console remembers the explicit database for the original reply table. Use `(c.unacked :billing "build/storage/shop.sqlite")` after reconnecting and fetch the receipt from that same database. The [hosted SPARK entry point](receipt_host.adb) and [guest actor](../sql/receipt_actor.adb) share the same [acknowledgement policy](../BUDGETS.md#when-can-we-reclaim-a-receipt).

You can exit the REPL. Alternatively, install and fund from a terminal using a source file and a temporary Space. Use one installation method for each revision.

```sh
./storage/install.sh build/storage/shop.sqlite shop storage/price.fnl 7 8 billing 50
build/storage/store fund build/storage/shop.sqlite billing 100 initial
```

In one terminal, start the server. Each listener serves a single named Space. Keep the socket in a local directory.

```sh
build/storage/store serve build/storage/shop.sqlite shop build/storage/shop.sock
```

In another terminal, boot the guest twice. Both commands start a new QEMU process. Each guest shuts itself down after returning the observed value.

```sh
./storage/boot.sh hvf build/storage/shop.sock
./storage/boot.sh hvf build/storage/shop.sock
```

Look in the **server terminal** for the guest reports. A typical run on Apple Silicon looks like this.

```text
LOAD shop rev=1 bytes=137 sponsor=billing ms=50
SETTLED attempt=1 charge=17292 ns
GUEST shop stored rev=1 value=56 loads=1 spent=415 hz=24000000
GUEST shop recovered rev=1 value=56 loads=0 spent=0 hz=24000000
```

Timing varies. The second guest's completion actor receives 56 in user mode and sends it back to the server. The server checks that acknowledgement. The second boot requests no code and spends no formula ticks. Booting and reading still take CPU time. Stop the server with Ctrl-C. After an abrupt kill, choose a fresh socket path when restarting with the same database.

Inspect the saved results with

```sh
build/storage/store balance build/storage/shop.sqlite billing
sqlite3 -header -column build/storage/shop.sqlite \
  'SELECT space,revision,sponsor,ms,units,rate,total,reads,spent,returned,hz
     FROM programs LEFT JOIN results USING(space,revision)
    ORDER BY space,revision;'
```

A blank total means that revision has no committed answer. Zero is a valid answer. The `reads` bit mask uses 1 for units, 2 for rate and 3 for both. On success `spent + returned` equals the grant in virtual counter ticks.

## What the storage service promises

- **Installation.** [The host](../spaces/guest.lua) reads one named Space's `total` definition and current integer inputs. The [SQLite server executable](server.c) appends one immutable revision containing the source, compiled chunk, units, rate, sponsor and grant in a single transaction. Reinstalling creates a new revision even if the values happen to match.
- **Reserve.** When the [guest](guest.inc) asks for a total, the [ledger](ledger.inc) first finishes any pending publication and checks the current revision. Cached answers are free. Otherwise it reserves the full cap in a short `BEGIN IMMEDIATE` transaction. Another server sees `held` for that revision. A Space that cannot afford its cap sees `unfunded`. Neither response loads code. No SQLite transaction stays open while the guest runs.
- **Run.** CPU 2 admits grants from 1 to 250 ms. CPU 0 uses the existing [Keel credit accounting](../kernel/fuel.adb) and virtual timer. The measured work includes loading the Lua chunk, running it and reading its inputs. Host compilation, transport and storage are outside this account.
- **Settle.** The server checks that the reported spent and unused ticks add up to the grant. It records them with the clock frequency and charges once, rounding up to whole nanoseconds. Unused credit becomes available immediately. A successful receipt includes the answer and read mask. A fault or exhaustion still costs CPU and leaves no answer. The Fennel guest can try again on a later boot if it can pay for a new grant. A failed native job needs a new request ID.
- **Publish.** A separate transaction checks the latest revision. A current receipt becomes the one published answer for that revision. A superseded receipt becomes `stale`. Its work still cost CPU. SQLite uses WAL and `synchronous=FULL`. The server acknowledges publication after commit.

## Does a retry cost another grant?

| Server dies | What the next guest sees | Sponsor impact |
|---|---|---|
| After reservation, before the receipt commits | `held`. The server cannot tell whether the worker ever ran. | Full cap remains reserved. No automatic retry or refund. |
| After the receipt commits, before publication commits | `recovered` if the revision is current. A newer revision gets its own admission check. | One measured charge. No repeat of the old work. |
| After publication, before the reply | `recovered` for the same revision. | One measured charge. |

The balance is in nanoseconds so reboots with different timer frequencies can use the same account. At all times `funded = available + held + spent + forfeited`. To investigate a hold, get its attempt ID from the server log or run

```sh
sqlite3 -header -column build/storage/shop.sqlite \
  "SELECT id,space,revision,sponsor,grant_ns FROM attempts WHERE state='held';"
```

Only after confirming the original worker has stopped, an operator can **give up the entire reserved amount**. For example, if the stuck attempt belongs to billing and has ID 17, the command is `build/storage/store forfeit build/storage/shop.sqlite billing 17`. This is irreversible. The amount appears under `forfeited` because actual elapsed time is unknown. The next boot can run a Fennel formula again using available credit. For native work, stage a fresh request ID after forfeiture. That new attempt has its own cost. Adding funds alone never clears a hold.

The [test script](check.sh) kills real server processes at all three points and reboots the guest. It also checks concurrent reservations across Spaces, superseded receipts, an input change during execution, a fault and a looping program that exhausts 2 ms twice with a refill between boots. These are process-crash tests on one Mac. Disk failure and power loss are outside the test.

## Network grants

The [live desktop](../display/README.md#send-udp-from-drawterm) and [standalone network profiles](../net/STACK.md) use the same [host worker](network.inc). It uses the same `balances` view and `attempts` table as clerks. A [refuel request](../net/STACK.md#run-out-of-credit-and-resume-a-packet) names the actor, sponsor, whole milliseconds and a sponsor-scoped reference. A short `BEGIN IMMEDIATE` transaction checks for replay and available funds, saves the ELF actually loaded at boot, records the boot and actor in `network_grants` and holds the cap. The worker sends the grant to the guest only after commit. Standalone networking uses the private `:network:` prefix. On the desktop, drawing and networking share the `:display:` ledger epoch and reference scope. The two groups keep separate images and counters under one `native_boots` row. Shutdown validates both sets of receipts before committing the refunds. Repeating a successful reference never issues a second grant. A refusal for insufficient funds creates no reservation.

While an actor has credit, the full grant is held. Use `(cadet.network)` for live usage. Exhaustion settles the consumed ticks immediately on observation. On shutdown the worker checks all four retirement receipts and refunds surviving grants together. Each charge is rounded up to whole nanoseconds once per grant. The state `published` here means a normal retirement with the receipt in SQLite. A network packet has no Space result. For a saved collection you can inspect its history with

```sh
sqlite3 -header -column .cadet/sponsors.sqlite \
  'SELECT n.boot,n.actor,a.sponsor,n.ref,a.id,a.state,a.grant_ns,a.charge_ns,
          a.spent AS spent_ticks,a.returned AS returned_ticks
     FROM network_grants n JOIN attempts a ON n.attempt=a.id ORDER BY a.id'
```

Disconnecting the REPL leaves the worker responsible for any outstanding clerks and refunds. If the **worker** dies before committing a receipt, the same conservative hold rule applies. The SQLite ledger survives reboot. A packet and its suspended continuation exist only in that VM.

## Scope

The database holds one account per sponsor name. The host trusts the installer to name the sponsor and the local guest to report Keel's counters. The ledger persists credit and receipts. Guest registers and a running Lua stack do not survive reboot. Earlier databases keep their cached answers. Old executions have no ledger entries, and new work needs an explicit deposit. Rebuild guest and server together for the updated protocol. The [live native launcher](../LOADER.md#disconnect-and-come-back) uses this ledger too. The hosted `cadet.fund` instruction meter and direct Fennel `cadet.submit` still use session grants.

This prototype implements a specific application view of a Space. `cadet.install` copies the saved `total` formula and the two inputs. Later journal edits require a new installation. Fennel results remain in SQLite, separate from the original journal. For native jobs, `cadet.recover` can import the committed answer into the original fork after checking its versions. The database retains old revisions. General key scans, fork reconciliation in SQLite, live replication and arbitrary file storage remain future work.

The [serial protocol](protocol.h) uses little-endian 64-bit words and one guest at a time per listener. The existing [guest worker](../formula/live-worker.c) supports integer outputs, a 448-byte compiled chunk and the hosted 120-byte Fennel source limit. Install trusted local programs only. There is no guest disk driver or database library in Keel.
