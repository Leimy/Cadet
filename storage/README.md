# Boot twice, compute once

A four-CPU Keel guest asks a hosted storage server for a result. When the current revision has no result, the guest requests the application, runs it on a sponsor's timer grant and writes back the answer. A second boot reads that answer even if the storage server has also restarted.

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

The Mac compiles the saved Fennel source into stripped Lua 5.4 bytecode during installation. The guest contains a Lua interpreter and a storage client. Changing the application requires a new installation only. The guest requests the bytecode itself. No REPL has to be running during either boot.

## Run the experiment

From Keel with the [cross toolchain](../README.md#reproduce-on-apple-silicon), system SQLite development headers, the `sqlite3` command, QEMU and `timeout` available, run

```sh
./storage/build.sh
./storage/check.sh hvf
```

Use `tcg` in place of `hvf` for emulation. The check creates a disposable database, prints its location and starts a fresh server for each boot. Two deliberate server kills test recovery. The messages about signal 9 are expected. No saved REPL collection is opened.

## Try your own program

Start `./spaces/repl.sh --fresh`. A fresh session is useful for leaving personal Spaces alone. The following creates a fork called `shop` and installs it in SQLite.

```fennel
(cadet.fork :main :shop)
(cadet.put :shop :units 7)
(cadet.put :shop :rate 8)
(cadet.define :shop :total "(fn [s] (* (s.get :units) (s.get :rate)))")
(cadet.install :shop :billing 50 "build/storage/shop.sqlite")
```

Here `billing` sponsors a 50 ms grant per execution attempt. You can exit the REPL. Alternatively, the following command performs the same installation from a source file using a new temporary Space. Use one installation method for each revision.

```sh
./storage/install.sh build/storage/shop.sqlite shop storage/price.fnl 7 8 billing 50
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

Look in the **server terminal** for the guest reports. Example from a run with a fresh database on Apple Silicon:

```text
LOAD shop rev=1 bytes=137 sponsor=billing ms=50
GUEST shop stored rev=1 value=56 loads=1 spent=835 hz=24000000
GUEST shop recovered rev=1 value=56 loads=0 spent=0 hz=24000000
```

Timing varies. The second guest's completion actor receives 56 in user mode and sends it back to the server. The server checks that acknowledgement. The second boot requests no code and spends no formula ticks. Booting and reading still take CPU time. Stop the server with Ctrl-C. After an abrupt kill, choose a fresh socket path when restarting with the same database.

Inspect the saved results with

```sh
sqlite3 -header -column build/storage/shop.sqlite \
  'SELECT space,revision,sponsor,ms,units,rate,total,reads,spent,returned,hz
     FROM programs LEFT JOIN results USING(space,revision)
    ORDER BY space,revision;'
```

A blank total means that revision has no committed answer. Zero is a valid answer. The `reads` bit mask uses 1 for units, 2 for rate and 3 for both. On success `spent + returned` equals the grant in virtual counter ticks.

## What the storage service promises

- **Installation.** [The host](../spaces/guest.lua) reads one named Space's `total` definition and current integer inputs. The [SQLite server executable](server.c) appends one immutable revision containing the source, compiled chunk, units, rate, sponsor and grant in a single transaction. Reinstalling creates a new revision even if the values happen to match.
- **Read.** The [guest](guest.inc) first asks for the latest revision and its optional total. On a miss it requests exactly that revision's program and inputs. A version remains readable even while a new one is installed. No SQLite transaction stays open while the guest runs.
- **Run.** CPU 2 admits grants from 1 to 250 ms. CPU 0 uses the existing [Keel credit accounting](../formula/fuel.adb) and virtual timer. The measured work includes loading the Lua chunk, running it and reading its inputs. Host compilation, transport and storage are outside this account.
- **Publish.** A short `BEGIN IMMEDIATE` transaction checks the current revision and validates the reply. There is at most one successful result per Space and revision. A stale completion cannot replace a newer result. The server stores the result, read mask, spent ticks, refund and counter frequency together. With WAL and `synchronous=FULL`, it commits before sending the acknowledgement.
- **Recover.** Missing results can be recomputed. Once committed, a lost acknowledgement does not require recomputation. The guarantee is one committed answer per revision. A crash before commit can cost another execution and a new grant. The sponsor name is a trusted installation label. There is no durable bank of sponsor funds across reboots.

## Failure cases checked

The [test script](check.sh) interposes on the storage process at three points. It pauses before validation while another installer changes the rate. It also kills the server after inserting the result but before commit, and after commit but before acknowledgement. The first kill leaves no committed row. The second leaves exactly one. A looping Fennel application exhausts a 2 ms grant and publishes nothing. These are process-crash tests on one Mac, with no simulated disk failure or power loss.

## Scope

This prototype implements a specific application view of a Space. `cadet.install` copies the saved `total` formula and the two inputs. Later journal edits require a new installation. Results remain in SQLite, separate from the original journal. The database retains old revisions. General key scans, fork reconciliation in SQLite, live replication and arbitrary file storage remain future work.

The [serial protocol](protocol.h) uses little-endian 64-bit words and one guest at a time per listener. The existing [guest worker](../formula/live-worker.c) supports integer outputs, a 448-byte compiled chunk and the hosted 120-byte Fennel source limit. Install trusted local programs only. There is no guest disk driver or database library in Keel.
