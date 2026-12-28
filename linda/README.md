# Who packs the next order?

Two workers pack widgets. Customers order 25 for the east depot and 10 for the west. Leave two pick tickets in a Space. Neither customer has to find a worker, and neither worker has to know who placed the orders.

From a [source checkout](../README.md#reproduce-on-apple-silicon), run `./policy/host.sh` once, then try this on the Mac. It uses a fresh practice collection.

```sh
./spaces/repl.sh --fresh linda/packing.fnl
```

Both workers read the same carton size. Each takes a ticket and leaves a result. The dispatcher waits for both results. Either worker can take either job. The total is **35 widgets in four cartons**. For a ticket created by a real offline sale, [follow one order through the crashes](../warehouse/README.md#follow-one-order-through-the-crashes).

## Try a single ticket

Run `./spaces/repl.sh --fresh` and type these forms.

```fennel
(global linda (require :linda.tuples))
(global t (linda.open c :main))
(t.out [:pick :east 35])
(t.rd  [:pick t.any t.int])
(t.in  [:pick t.any t.int])
(t.inp [:pick t.any t.int])
```

- `out` leaves a tuple, an ordered group of values. Post the same ticket twice and you get two separate copies.
- `rd` reads a match and leaves it there. The first field must be `:pick`, the second can be anything and the third must be an integer.
- `in` takes one match. Like `rd`, it returns `["pick" "east" 35]`. It also removes that copy.
- `inp` and `rdp` return `nil` immediately on a miss. Inside `t.run`, `in` and `rd` suspend the calling coroutine on a miss. Outside a run, a blocking miss gives an error.

Try `(c.show :main)` before and after `in`. Each tuple has its own record. You select a ticket by **what it says**, without knowing its key. Look at the two requests in [packing.fnl](packing.fnl).

```fennel
(local [_ _ capacity] (t.rd [:carton :widgets t.int]))
(local [_ depot units] (t.in [:pick t.any t.int]))
```

Every packer needs the carton size. Only one packer should act on a particular ticket.

## What if two guests have a copy?

**Taking something from a fork only changes that fork.** The workers need the Station's agreement before acting on shared work. Try [the guest check](check-station.fnl) with QEMU and the [build tools](../README.md#reproduce-on-apple-silicon). The Station and two desktop guests are temporary and local.

```sh
./display/live-build.sh
./spaces/repl.sh --build
./fnl linda/check-station.fnl
```

Both desktops fork the Station at the same revision and see the same 35-widget ticket. On each fresh fork the worker asks for a claim.

```fennel
(c.fork :shared :try)
(local t (linda.open c :try))
(local (ticket status) (t.claim [:pick t.any t.int]))
```

The check submits A's removal first, then B's deliberately stale proposal. A sees `stored 2`, packs the order and publishes the result. B sees `already` and gets no ticket. That status only says the parent already reflects the removal. It doesn't establish who did it. After a Station reboot, a fresh connection sees the result and no pick ticket.

Use `claim` for a one-shot removal. It can strand work if the caller dies. **Choose `reserve` before work begins when another worker may need to take over.** An earlier deletion cannot be recovered by switching APIs later.

## Recover a pick ticket

Rebuild the Station and client from this checkout using the commands above. Run the [crash and handoff test](check-recovery.fnl) with temporary local guests.

```sh
./fnl linda/check-recovery.fnl
```

One ticket changes in place. Its revision identifies the worker's attempt.

| Revision in the test | What happened | What the Station remembers |
|---|---|---|
| 1 | An order arrives | Pick 35 for the east depot |
| 2 | Sol reserves it and the desktop guest dies | Sol holds the original order |
| 3 | After a Station restart, the supervisor gives the job to Nia | Nia holds the same order. Sol's revision 2 is stale. |
| 4 | Nia publishes four cartons. The UDP reply is lost. | The result and its receipt survive a second Station reboot. |

Here are the calls from the example, starting with one pick ticket on a connected Station. Use the same Space handle for these steps. In the test, separate Fennel sessions open it on each desktop.

```fennel
(global linda (require :linda.tuples))
(global s (linda.open c :shared))
(global sol (s.reserve [:pick s.any s.int] :sol))
(s.jobs)
```

The supervisor can find the key and current holder with `jobs` even if Sol's guest is gone. For the first ticket on the test Station, the key is `:tuple-1`. The supervisor explicitly moves the observed revision. There is no timeout.

```fennel
(global observed (s.inspect :tuple-1))
(global nia (s.handoff observed :nia))
(s.finish sol [:packed :east 35 9])
(s.finish nia [:packed :east 35 4])
(s.inspect :tuple-1)
```

Keep the original handle with each computation. Sol gets `nil` and `stale`. If Sol finishes before the handoff, the handoff gets `closed` and Sol's result stands. The Station also refuses an ordinary merge over a managed ticket. Even handing the job back to Sol gives it a new revision.

A successful operation returns a handle and `stored`. A retry of the same request while its receipt is current returns `duplicate` and the original revision. A different result on the same completed attempt returns `conflict`. After losing a completion reply, reconnect and retry with the **original** handle and result. After an uncertain reservation, inspect the existing jobs before requesting another. A new wildcard search could pick a different order.

Worker names use 1–24 lowercase letters or digits, excluding `none`. The `:working` tag leaves 231 encoded characters for the original order. Completion replaces that order with the result. The finished record remains readable and cannot be reclaimed or edited by this protocol.

**One accepted publication per ticket.** Both workers may do the calculation. These trusted owner sessions simulate the supervisor and workers. Names label attempts and do not authenticate independent principals. A disconnected worker may continue packing physical boxes. The [shipping example](#ship-once-after-a-crash) shows how a receiving service checks the ticket and rejects duplicate dispatch. For offline sales, [allocate rights before disconnecting](../warehouse/README.md). See [verification](../VERIFICATION.md#recoverable-pick-tickets).

## Ship once after a crash

Imagine the carrier adds an order to its truck manifest. The shipping actor dies before you hear back. Silence could mean either that the order never arrived or that the reply got lost. **Retry the same completed ticket.** Its identity is the Station Space ID and ticket key, independent of the sender or boot.

The simulated carrier accepts the consignment by inserting a single immutable row in the Station Space. That row is also the receipt. Its revision is the tracking number within that Space. Two orders going to the same place with the same contents still get different numbers.

From the repository root, use QEMU and the [build tools](../README.md#reproduce-on-apple-silicon). The first two commands build the normal guests and Fennel console. The third builds a separate Station application that pauses only after it commits a dispatch.

```sh
./display/live-build.sh
./spaces/repl.sh --build
./sql/build.sh --dispatch-cut
./fnl linda/check-shipping.fnl
```

The [test](check-shipping.fnl) uses private local guests and disposable disks. It verifies the dispatch committed with zero replies, kills the Station guest, then reopens the disks with the normal application. A replacement client and the original sender both recover tracking number 4. Two clients race on a second, identical order and both get number 8. Each order has one manifest entry.

### Try it from the connected REPL

On an updated Station, continue from Nia's [completed ticket](#recover-a-pick-ticket) above. The example assumes `:tuple-1` was the order key.

```fennel
(global packed (s.inspect :tuple-1))
(s.ship packed)
(s.ship packed)
(s.manifest)
```

The first success returns a receipt and `stored`. The next returns the same receipt and `duplicate`. After a reconnect you can inspect the ticket again. Its `tracking` field appears once the carrier accepts the order. You can also see the protected key `:dispatch-tuple-1` in `(c.show :shared)`.

Only completed tickets containing `[:packed depot units cartons]` qualify. The depot is a word token and both counts must be positive integers. The Station checks the completion revision, packer and exact contents. A stale handle gets `stale`, changed contents get `conflict`, and an unfinished or unsuitable ticket gets `unpacked`. The Station reserves `dispatch-tuple-<number>` for manifest entries. A regular merge cannot create, edit or delete them.

**The experiment ends at carrier acceptance.** No physical shipment is sent. An external carrier must durably enforce the same order ID at its own dispatch point. A local receipt cannot undo two independent pickups. Creating a new ticket for an uncertain shipment would authorize another order. The prototype retains one record per shipment and assumes no rollback or cloning of the authoritative disk. See [what was verified](../VERIFICATION.md#shipping-retries).

## Parallel workers

Use the same Space for a numerical job. The producer publishes six tuples like `[:tile 2]`. A worker asks for **any** available tile, computes it, publishes the result and asks again. It never needs a list of its peers. The reducer checks each tile number exactly once and adds the six escape-time sums. This is the task pool approach to [Linda parallel programming](https://lindaspaces.com/book/chap3.html).

```sh
./display/live-build.sh
./spaces/repl.sh --build
./fnl linda/check-parallel.fnl
```

[The experiment](check-parallel.fnl) uses one local Station and an independent desktop guest per worker. Each hosted Fennel process runs [the same loop](mandelbrot.fnl). Each desktop sends requests over guest UDP to the Station, where the SQLite actor serializes claims and results. A lost race means trying another tile. A missing tile ends this worker because the producer published the entire batch before the workers started.

Each tile covers every sixth scan line of a 960 × 720 Mandelbrot image, spreading expensive pixels across workers. The check compares both runs with a direct, untiled calculation. Three local trials returned **122,003,384** in every case. Median wall time was 1.844 seconds with one worker and 1.056 seconds with two (1.75×). The pair processed three tiles each. Timing includes starting the REPL processes, coordination and arithmetic. It excludes VM startup, producing tasks and checking results.

The arithmetic runs on the Mac. The guest owns the shared queue. This measures one coarse-grained job on one machine. Each reservation scans a snapshot and each state change commits to disk. Small messages, frequent barriers or exchanging matrix boundaries would stress those costs. There is no MPI or PVM benchmark here.

## Native workers on two Macs

One Mac hosts a private Keel Station and a worker guest. A second Mac runs another worker guest. Each worker asks for any available `[:tile i]` in the same Linda Space and publishes `[:result i sum]` at the revision it claimed. A faster worker can take the next available tile without waiting for its peer.

From a [source checkout](../README.md#reproduce-on-apple-silicon) with QEMU, run this on an Apple silicon Mac. Replace the hostname with a second Apple silicon Mac accessible over SSH. Omit the hostname and `--portable` to run both workers locally.

```sh
./linda/build.sh
./fnl linda/check-native.fnl stud1.local --portable
```

The [harness](check-native.fnl) starts fresh guests and disposable volumes. It leaves the normal Station alone. SSH stages the worker bundle and carries control and observations. The guests exchange claims and results via UDP, with Ethernet frames carried over the LAN. The portable bundle includes QEMU. Four vCPUs per guest is the default. `--cpus` and `--peer-cpus` select the worker guest sizes. Each still runs one numerical worker. Use `--trials 1` for a quick run.

### Where the computation runs

The [hosted Fennel controller](node.fnl) matches tuples, reserves work, monitors progress and renews 250 ms grants from a finite guest ledger. The [worker ELF](build.sh) occupies the network application slot in each private desktop. The desktop boots that program from its collection. The [SPARK routine](tiles.adb) computes the tile and appends its sum to the completion message inside the guest. The existing user-mode [channel adapter](../net/client-service.c) hands this to the separate UDP, IP and NIC actors. The Station's guest SQLite actor decides whether the revision can publish. Keel knows nothing about tiles or Linda.

The numerical job covers 1,920 × 1,440 pixels, up to 600 iterations per pixel, spread over six interleaved tiles. The integer-only actor ABI uses 26 fractional bits with division toward zero. This workload differs from the floating-point hosted demo. Regenerate the six expected sums with `./fnl linda/reference.fnl`. That independent serial program walks the entire raster in row order. Every run checks each tile separately, for a combined escape count of **487,712,714**.

### Measuring the run

A three-trial run on the laptop and `stud1.local` with four vCPUs per worker guest gave these times in seconds.

| Workers | Trial 1 | Trial 2 | Trial 3 | Median |
|---|---:|---:|---:|---:|
| Laptop alone | 1.490 | 1.471 | 1.472 | 1.472 |
| Laptop and peer | 1.026 | 0.962 | 0.924 | 0.962 |

The median speedup was **1.53×**. Both Macs completed three tiles each in these paired trials. The laptop's monotonic clock times the start signal through worker completion reports. This includes coordination, networking, computation, refueling and result publication. Packaging, boot, seeding and the final check are outside the interval. The small sample and six coarse tasks limit what this says about scaling.

### Losing the remote worker

The fault trial pauses after the laptop publishes two results and the peer publishes one. It lets the peer claim the fourth tile, buffers its outgoing completion frame and kills that QEMU guest. The remote Mac and its test relay stay up to deliver the delayed frame later. The harness checks that three results and one outstanding claim are durable and releases the laptop. The local worker receives no ticket ID or takeover instruction. After finishing the other available work it watches the held ticket for 750 ms. If the revision stays unchanged it asks the Station to transfer that exact attempt and recomputes the tile. The same supervisor runs during healthy trials.

A slow worker can trigger unnecessary recomputation. The [revision check](../VERIFICATION.md#recoverable-pick-tickets) makes that safe. If the peer finishes first, the transfer loses. If the transfer wins, the old attempt can no longer publish. The test releases the original frame after recovery and expects `closed`. Six creations, six claims and six completions give revision 18. Exactly one handoff gives revision 19. The late result adds nothing.

In the halfway test, the laptop published five results and the peer published one. Ticket `tuple-5` moved from revision 13 to 18. Recovery finished at revision 19 in 2.626 seconds, including the test barrier, guest shutdown check and timeout. The deliberate guest kill can print `missing resident receipt`. The harness requires abnormal guest termination followed by successful recovery.

This tests losing a worker while its Station remains reachable. Loss of the Station itself would stop new authoritative claims and commits until recovery.

## Scope and checks

[The library](tuples.fnl) implements a subset of [Linda's tuple operations](https://lindaspaces.com/book/chap3.html). There is no process-generating `eval`. It scans a small Space and matches fixed-length vectors of integers and word tokens with optional hyphens within Cadet's 240-character encoded value limit. Reserve keys of the form `tuple-1` for the library. On the warehouse Station, `order-<generation>-<sale>` and its `dispatch-` record are managed. Use `jobs`, `inspect` and `reserve` to work with those orders. Match order is unspecified. Use `(c.compact :main)` if the practice journal's eight-event tail fills.

The wait queue belongs to one open handle in one hosted Fennel process. If all tasks are waiting, the run reports a missing producer. In the guest test, matching and packing still run in hosted Fennel. Guest storage and network actors handle the forks, UDP and the authoritative commit. Keel has no tuple operations.

Run `./spaces/repl.sh --fresh linda/check.fnl` for duplicate tickets, type matching, compaction, competing waiters and stale claims. The [Station revision checks](../net/space_guard.ads), [TLA+ model](../net/model/Shared.tla) and [Lean theorem](../net/model/Shared.lean) address stale writes to a serialized parent. They do not prove the Fennel scheduler, matching or completion of a packing job.
