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

## Pair a worker Station

The laptop owns a private image Space per job. A second Apple silicon Mac offers 32 workers. Both need macOS 15 or later and a trusted LAN. Apple Virtualization must allow a 10-vCPU guest here and a 34-vCPU guest there. The desktop and the two guests for storage and observation also need memory. A pre-existing general Station on the peer can keep running.

**Use matching versions of Cadet and Cadet Station.** For the downloads, follow the [Preview 7 pairing steps](../release/README.md#pair-a-second-mac). Preview 5 predates the standalone app. On a paired Mac, open `~/Applications/Cadet Station.app`. When the window says **Ready**, choose **Spaces → Paint Mandelbrot… → Both Macs** on the desktop. Quit Station to stop listening and retire the guest. Neither Mac needs a terminal or a login item while you work.

### First pairing or update

Quit **Cadet Station** if it is running. If you still have the [Preview 5 worker](https://github.com/Leimy/Cadet/blob/v0.1.0-alpha.5/linda/README.md#pair-a-worker-station) running in the background, run `touch ~/.cadet-worker/stop` on the worker Mac and let its current job finish. Both versions listen on port 49741.

Sign in to both Macs so the VM helpers can use the login Keychain. If you are building from source, run these commands in the desktop checkout.

```sh
./mac/build.sh
./fnl linda/workers.fnl install stud1.local
```

The matching desktop bundle also includes the installer. From its `Contents/Resources` directory run `../MacOS/host-fnl linda/workers.fnl install stud1.local`. Replace the hostname with the one you intend to use in the app. This one-time SSH transfer requires noninteractive IPv4 SSH access. It stages the app under `~/Applications`, preserves the projections and records the LAN address. Reinstall if that address changes. Open the app on the worker Mac and allow local network access if prompted.

**Enrollment** runs a temporary Keel guest on each Mac. Each guest generates its own X25519 key pair inside its UDP actor. The installer prints both public keys and exchanges them over the existing SSH setup connection. This is when you decide which two Stations to trust. The desktop can select a worker by its paired name. The worker accepts one pinned desktop. The app never learns a replacement key from a job. A mismatch stops pairing. Keep the original files when updating.

### The identity Space

This Station has one durable revision. Its public view gives you the algorithm, revision and public key. The [private interface](../net/identity.h) lets the transport use the key in its handshake. There is no operation for reading the private key, publishing edits or forking a second Station with the same identity. The Space lives in the UDP actor’s address space. This is a specialized sealed record, outside the general SQLite collection and the REPL.

| File | Meaning |
| --- | --- |
| `~/.cadet-worker/runtime/identity.raw` on each Mac | A dedicated 1 MiB VirtIO block volume. Sector zero holds the authenticated public view and encrypted private key. |
| Login Keychain, `com.leimy.cadet.station.volume.v1` | Independent local unlock value used by the VM helper |
| `~/.cadet-workers/HOST.key.v2.pub` on the desktop | Expected worker public key |
| `~/.cadet-worker/runtime/desktop-v2.pub` on the worker | Expected desktop public key |
| `~/.cadet-workers/HOST.key` and `~/.cadet-worker/runtime/pair` | Separate shared secret for host resource admission and carrier integrity |

Run `./fnl linda/workers.fnl status stud1.local` to check connectivity. Compare `station` with the public key shown in the worker window. It stays the same when `instance` (app launch) or `pid` (guest process) changes. Status checks the management connection. Running a paired job also exercises the guest handshake. Expect `permitVersion` 4, `paintVersion` 7, `mergeVersion` 2 and `rejoinVersion` 2. The worker Mac needs 34 available virtual CPUs to offer 32 rendering slots. A Mac supporting 10–33 can offer recovery only for disks it already owns.

**First pairing and restart.** Only enrollment can create a blank volume. The guest [reads entropy](../mac/board/entropy.adb), generates the key, seals it with Monocypher XChaCha20-Poly1305, flushes and verifies the record. The app publishes the new volume with an exclusive rename. Normal boots attach it read-only. A locked Keychain, missing volume, invalid record or changed pin stops the paired operation. If macOS asks for access after an app update, verify which helper is requesting it. Losing either the volume or its unlock value requires deliberate new enrollment and exchanging new public keys with peers.

**Upgrading from version 3.** The matching installer pairs two new guest identities without importing the earlier Mac seeds. Check the two printed public keys, restart the Station and run a paired job before retiring the old `~/.cadet-worker/runtime/identity` files. Keep the host pairing files and projection disks. Later installs with an existing v2 public pin reopen the volumes and check the saved pins.

**Portability.** [The 512-byte record](../net/identity.c) uses byte offsets and a versioned schema, independent of CPU word layout. The transport needs three [device operations](../net/identity.h) for reading, committing and obtaining entropy, plus a 32-byte unlock grant. Apple’s [VirtIO adapter](../mac/board/identity-device.c) and [Keychain adapter](../mac/unlock.inc) implement those boundaries here. The build check cross-compiles the portable parts to freestanding Linux AMD64 ELF objects. A Linux VM launcher, unlock provider and AMD64 kernel port remain future work.

### What the app can do

The [native app](../mac/worker.m) accepts one paired job at a time. It starts a clean guest after each job. The [VZ helper](../mac/machine.m) attaches the selected volume and a virtual NIC. The [carrier](../mac/worker-wire.inc) uses TCP port 49741 for control and a second connection for live rendering. Recovery uses a separate UDP path. Guest actors construct and interpret the Ethernet, IPv4, UDP and Space messages. The Mac still owns the LAN sockets, pairing, disk attachment and VM lifetime. The Station bundle contains no host interpreter. The desktop still uses Fennel for its controls and retry queue.

### Encrypted guest traffic

The **Both Macs** option encrypts the Space requests, scene data, published pixels and per-row replies between the paired worker and the parent Station. The same guest code protects live rendering over the TCP carrier and recovery over UDP. Install matching apps on both Macs. The paired route refuses plaintext and older builds.

**Who authenticates what?** The [Mac controls](channel.fnl) use HMAC-SHA-256 for job setup and a separate key for frame fragments. They protect host resources such as VM launches and disk attachment. The worker guest checks a [SPARK permit](authorize.adb) covering the session, operation and parent ID, plus the child ID on replay. Even a valid host permit cannot open a guest Space connection by itself.

1. The [SPARK launcher](../net/initial/network.adb) grants the dedicated devices, unlock value, enrollment mode and one peer pin only for a paired UDP launch. Fresh session entropy comes from the guest driver. A local-only parent receives none of these grants.
2. The [worker](../net/client-udp.c) and [parent](../net/udp.c) perform a two-message [Noise KK handshake](https://noiseprotocol.org/noise.html) in EL0. Both already know the other Station's static public key. They combine their static and fresh ephemeral X25519 keys using the `Noise_KK_25519_ChaChaPoly_BLAKE2b` pattern. Neither handshake message carries work. The parent waits for a valid first data record under the fresh keys before replacing an active session.
3. The [record code](../net/paired.c) uses separate ChaCha20-Poly1305 keys for requests and replies. The record header authenticates direction and sequence. The request ID is packed into 16 bytes to keep the 1,472-byte UDP limit. The paired virtual port is 7003. The encrypted transport runs on the UDP actors' existing grants. The kernel only maps pages and delivers notifications as before.

**If either guest reboots**, the connection ends. Fresh guests negotiate new keys before replaying saved work. An old packet cannot complete a new request. The [recovery actor](#recover-a-paired-workers-tiles) resends committed rows under the new keys. The parent checks the original reservations, including any that changed hands while disconnected. Work still in RAM can be lost. A render does not resume at the interrupted instruction.

**Trust boundary.** The relays forward opaque Space bodies. Addresses, lengths, timing, public keys and authenticated control messages remain visible, including Space IDs, progress, timing traces and the checksum benchmark's comparison results. The guest never sends its private key over the console. Each Mac controls the unlock grant, VM memory, virtual entropy device, pairing, boot image and disks. Someone controlling the host could recover the key. Copying the disk alone does not supply the unlock value. This experiment provides no protection against a compromised host. Local observers can still read the image. Ordinary data disks, the separate REPL network demo and local-only links get no encryption from this feature.

## Forty workers and 240 tiles

How much of the benefit of 32 more CPUs survives a trip through a durable tuple Space? Run the [benchmark](check-farm.fnl) from the same Apple silicon checkout. It defaults to Apple Virtualization and uses the [paired worker Station](#pair-a-worker-station) for 40 workers. See the [two-Mac requirements](../mac/README.md#watch-a-mandelbrot-space).

```sh
./fnl linda/workers.fnl status stud1.local
./fnl linda/check-farm.fnl stud1.local --trials 3
```

Omit the host for the two local cases. For the previous QEMU comparison build `./linda/build.sh` and pass `--accel hvf --portable`. Use `--only 40` with a host to run just the distributed case. The default is one trial. The worker guests need 4, 10 and 34 vCPUs for one, eight and 32 workers respectively. The laptop also runs a four-vCPU Station. These are virtual CPUs. The test does not pin physical cores.

Each tile contains 24 interleaved lines of a 7,680 × 5,760 Mandelbrot raster. Two [Fennel coordinators](coordinator.fnl) read the same initial snapshot and search from opposite ends. Only a successful claim starts work. Since no producer adds work during this run, meeting a ticket taken from the opposite end completes the search.

### Where the code runs

The Mac [compiles Fennel to Lua bytecode](vm.sh) at build time. During rendering each worker guest runs its own copy in a [Lua actor](vm.c) with a one-second CPU grant. This is a trusted benchmark program with integer arithmetic, strings and tables, a fixed allocation arena for one trial and no Lua standard libraries. It communicates through two message pages. It has no NIC mapping or access to the workers' private memory.

A [SPARK dispatcher](farm.adb) in each worker guest accepts requests to exchange a Station datagram through the network actors, start workers or collect their results. It creates one child in its own address space per claimed tile. Each gets a one-second grant from the dispatcher's finite allowance, zero delegated rights and no child slots. Keel dispatches them on distinct vCPUs and returns unused time on collection. The Station accounts for its own actors separately.

The Macs boot the VMs, seed the Space, relay Ethernet frames, time the run and check the answers. Each worker guest receives a 40-byte serial start command. A surviving guest returns a 104-byte summary plus eight bytes per reclaimed ticket. No reservation, tile assignment or result goes through the serial console during computation.

The disposable Station's [guest owner](../net/initial/network.adb) can renew exhausted actor grants through its own bookkeeper for at most 16 transactions after boot. Each selected actor gets 250 ms per renewal. Ordinary Stations keep their existing funding policy. The benchmark stops making progress if the Station or its finite funding becomes unavailable.

### What overlaps

In the checksum benchmark, while the current wave computes, the coordinator publishes the preceding wave and reserves the next. That experiment retains a barrier so the preassigned control and failure injection have the same boundaries. [Images](#independent-workers-and-projected-tiles) use independent lanes. Each guest has at most one network request outstanding. The guests start independently after the common go signal. The [hosted comparison](farm-node.fnl) also waits for both first reservations before dispatching workers.

A [Linda batch](tuples.fnl) takes pairs of an observed job and a target worker or result tuple. For example, given two ready jobs in the same Station Space, the caller can inspect each receipt separately.

```fennel
(local claims (pool.batch :take [[a :east] [b :west]]))
(each [_ receipt (ipairs claims)]
  (print receipt.status receipt.revision))
```

A batch fits one UDP datagram, with at most 32 distinct numbered tuple keys and 1,435 bytes after the request tag. Use `:move` to transfer held jobs or `:finish` to publish results. The [Station's SQLite actor](../net/space-service.c) evaluates each row at its observed revision. All winning rows commit together. Stale, closed, conflicting and duplicate rows leave their keys untouched. A malformed row or storage error cancels the entire transaction. Retrying uses the original proposals, including their revisions.

### Measurements

Three trials against the same resident Station produced the following wall times for the **checksum** workload. The clock starts after boot, seeding and snapshot validation. Every trial checked all 240 results.

| Workers | Median shared | Speedup over one | Median preassigned |
|---|---:|---:|---:|
| 1 local | 15.948 s | 1× | 15.737 s |
| 8 local | 3.148 s | 5.07× | 2.868 s |
| 8 local + 32 remote | 0.650 s | 24.53× | 0.579 s |

With 40 workers the shared run took about 12% longer than preassignment. The remote workers processed 192 stripes in each trial. The first-wave overlap lower bounds were 29.0, 18.6 and 3.0 ms. The image workload below spends considerably more time publishing results.

Run just the distributed case and its hosted comparison. The hosted comparison, deliberate guest-loss tests and legacy QEMU modes use disposable SSH-staged peers. They have no permission to kill the resident service. Each trial repeats the computation with six preassigned tiles per worker, using the same guests and no Station traffic.

```sh
./fnl linda/check-farm.fnl stud1.local --only 40 --trials 3
./fnl linda/check-farm.fnl stud1.local --only 40 --trials 3 --hosted
```

Before the resident worker service, three Apple Virtualization runs of the guest coordinator on 8 + 32 workers took **0.622, 0.754 and 0.778 s** for all 240 sums. Preassigned work took **0.797, 0.775 and 0.690 s**. The two medians (0.754 s and 0.775 s) were close compared with the variation between trials. Each run verified all sums and revision 720. The estimated lower bounds on first-wave overlap were 60.1, 25.1 and 51.5 ms. These measurements exclude VM startup and use the unpaced checksum workload.

#### Earlier QEMU/HVF measurements

These six guest measurements predate the final progress check and guest-managed Station renewals. With both enabled, a healthy control run took 0.648 s shared and 0.651 s preassigned, with zero takeovers. One run cannot establish a speed advantage.

| 8 local + 32 on stud1.local | Shared Space trials (s) | Median (s) | Preassigned trials (s) | Control median (s) |
|---|---|---:|---|---:|
| Guest Fennel | 0.574, 0.574, 0.569 | 0.574 | 0.545, 0.553, 0.548 | 0.548 |
| Guest Fennel, after rebuilding | 0.970, 0.605, 0.646 | 0.646 | 0.586, 0.571, 0.584 | 0.584 |
| Hosted Fennel | 1.175, 0.874, 1.048 | 1.048 | 0.555, 0.562, 0.545 | 0.555 |

Across the six guest runs the medians were about **0.590 s with the Space and 0.562 s preassigned**, or 95% of preassigned throughput. The guest path was about 1.78× as fast as the hosted median in this sample. The comparison includes removing the first reservation barrier and changes in work distribution. It cannot isolate the cost of serial I/O alone.

Five guest trials took six waves, with 48 tiles here and 192 on the peer, 26 Station requests and 168 virtual disk flushes. In the 0.970 s run the peer spent 783 ms waiting for Station exchanges, compared with 200–417 ms in the others. The laptop took a seventh wave, shifting the split to 56 and 184 tiles with 27 requests and 182 flushes. The two Fennel actors together used about 1 ms of charged CPU time in each trial. The waits include concurrent computation and do not pinpoint where the delay occurred.

For historical context, an earlier hosted comparison measured 7.628 s with individual tickets (`--scalar`), 1.186 s with batches (`--batch-only`) and 0.823 s with overlap (`--hosted`). Those are medians from a separate set of three trials per mode.

Timing starts after boot, seeding and the initial read. A laptop clock measures through the last completion report. The [harness](farm-guest.fnl) and dispatcher check vCPU identities and bound overlap using guest elapsed times, host send and receive times and a 100 µs margin. In the six earlier guest trials this bound showed at least 19 ms of common first-wave lifetimes assuming the guest counters track elapsed time. In the new healthy run it was inconclusive (0 ms), although both guests reported full waves on distinct vCPUs. This does not measure simultaneous physical core residency.

Each trial checks every sum against the [independent reference](reference.fnl) outside the timer. Regenerate the fixture with `./fnl linda/reference.fnl --farm`. The sum is **7,800,780,404** and the healthy final revision is 720 for 240 creations, 240 reservations and 240 results.

### Losing a batch

```sh
./fnl linda/check-farm.fnl stud1.local --loss
./fnl linda/check-farm.fnl stud1.local --disconnect
```

The remote guest on `stud1.local` commits its first 32 results, then publishes the next wave in halves. The test relay stops just that worker VM when the second half reaches the virtual NIC. The laptop guest knows nothing about the fault setting. From start through completion it receives no host recovery command, lost-ticket list or refuel.

| Guest experiment | Remote results kept | Reclaimed by laptop | Final revision | Wall time |
|---|---:|---:|---:|---:|
| `--loss` | 48 | 16 | 736 | 4.001 s |
| `--disconnect` | 48 | 48 | 768 | 3.743 s |

These are individual Apple Virtualization runs. Both checked all 240 sums and the exact keys moved. In the first test the relay delivers the actual delayed frame after recovery. All 16 proposals return `closed` without another write. In the second, the relay exits with the guest and 32 extra prefetched tickets need new owners.

**What makes takeover safe?** Once the searches meet, every ticket in this isolated benchmark has been taken. Before any moves, 240 creations, 240 claims and up to 240 completions give a maximum revision of 720. The [laptop coordinator](coordinator.fnl) checks that revision. If it falls short, the guest sleeps between observations. Progress resets the 750 ms timeout. After a quiet interval it reads a fresh snapshot, restarting if the Space changes during pagination.

The timeout only triggers a proposal. The Station checks each observed holder and revision in a transaction. If the original holder wins the race, the laptop skips the finished ticket. If the move wins, the replacement must publish using the new revision. A slow worker can waste CPU, but it cannot overwrite the accepted result. This assumes one recovery coordinator and a reachable Station. It does not address loss of the Station or arbitrary network partitions. See [proof scope](../VERIFICATION.md#batched-tickets).

Use `./fnl linda/check-coordinator.fnl` to exercise these races without VMs. The separate `./fnl linda/check-batches.fnl` harness still uses the QEMU board. Add `--hosted` to the two fault commands to try the older host-directed recovery path.

## Orbit

[Raytrace a scene and a fork](../mac/README.md#raytrace-orbit) with the same workers, guest SQLite Station, ticket rules and observers as Mandelbrot. [The starter](../mac/orbit.fnl) creates ordinary guest-backed Spaces and reads the requested fork and its immediate parent in one serialized REPL turn. For each panel it resolves up to 256 sphere Spaces in slot-name order. The desktop seeds a frozen copy of the scene in the **image Space** on the guest SQLite Station. The remote worker service receives the Space ID. No worker needs access to the desktop collection.

The first 240 revisions create tickets. Revision 241 holds both lights, cameras and object counts. The [codec](../mac/geometry.lua) packs three 14-bit coordinates, a 12-bit radius minus one and a base-three material digit into each integer. Each `objects-N` record holds up to 13 decimal codes within the existing 240-byte value limit. At most 40 records follow the manifest. Both [guest coordinators](coordinator.fnl) read the same revision over UDP, verify the Space ID, revision, page order and counts, then signal readiness. A changed revision or incomplete scene stops the reader before any tile can launch. Normal completion adds 480 ticket transitions to that initial revision. Reassignment adds one more per move.

[Farm](farm.adb) checks each panel and writes its header and codes to existing shared pages 20 and 21 during setup. A tile actor receives a read-only mapping for its panel and a separate writable output lane shared with three other trusted renderers. Each guest reads the geometry once per job. Workers check the mapped count and numeric bounds before decoding. The desktop still reads old four-field exports and single-record archives. Paired Orbit jobs require worker protocol `rays=4`. [Update the worker](#pair-a-worker-station) when switching builds.

The two 320 × 480 panels share a 640 × 480 image Space. Each pair of tickets addresses the same 32 × 40 area on opposite panels. The Fennel policy permutes 120 pairs and starts each lane with assignments on opposite sides. Later assignments follow availability. [SPARK](rays.adb) uses 16 × 16 samples per pixel for every panel, with integer arithmetic, 12 fractional bits, an area light, up to two reflections and a 62-colour palette. Every finish receives an independent revision.

For five or more spheres, the tile actor builds a **bounding volume hierarchy** in its private memory. It sorts object indices along the widest axis of each box and splits at the median. At most 127 boxes hold up to 256 spheres in leaves of four or fewer. A missed box skips its whole subtree using a stored next index. This keeps traversal iterative on the 16 KiB actor stack. Two ticks of padding accommodate fixed-point rounding. Equal distances prefer the original slot, shadow rays stop at the first blocker and the floor is handled separately. Small panels still use a linear scan. A dense cluster of overlapping boxes can still cost a full scan plus traversal. Tile grants remain finite.

### How much faster?

The [orrery](../mac/orrery.fnl) has 217 spheres on each side. The fork changes the central material and light. Both renderers traced 78,643,200 primary samples per image. In three matched 40-worker trials the median render time fell from **10.014 s to 1.527 s** (6.56× ratio of medians). The packed pixels matched each other and the live image in all three runs.

| Trial | Linear | Hierarchy | Speedup |
| --- | ---: | ---: | ---: |
| 1 | 9.792 s | 1.510 s | 6.49× |
| 2 | 10.019 s | 1.557 s | 6.44× |
| 3 | 10.014 s | 1.527 s | 6.56× |

The full linear scan can exceed the normal one-second tile grant. The [comparison actor](ray_trial.adb) gives each worker the same finite recurring grant for both algorithms in two disposable Keel guests. It uses the same renderer object as the farm. Six waves of 40 tiles keep each assignment on the same vCPU and alternate which algorithm runs first. The [test](ray-trial.fnl) adds the slower guest duration per wave, from dispatch through publication in shared memory. This includes rebuilding each tile's tree. It excludes moving the scene and pixels between machines, Station operations and the display. No synchronized clocks are required.

### Independent workers and projected tiles

A slow tile used to hold up every other worker in its guest. Now each [SPARK dispatcher](farm.adb) can collect one child and copy its 1 KiB output slice while other children on the same page are running. Four trusted copies of the renderer share that page. Each new tile gets a fresh child and grant on the available CPU. The [guest Fennel coordinator](coordinator.fnl) feeds the lanes, so a worker needs no network capability.

The image is a small experiment in **projecting a Space**. Follow one tile through the tree.

1. The Station owns the image. Both guests pin the input snapshot. Each guest reserves a subset of ready tile keys in batches, up to 8 here and 32 on the peer. Each successful reservation carries its own revision.
2. The guest assigns one key at a time to each free lane. The worker sees a read-only scene panel and produces that rectangle. Moving on to another reserved tile costs no Station exchange.
3. On Apple Virtualization each guest opens its own **child Space** in a [SQLite actor](projection.c). Its first revision names the parent, frozen input revision and pool. Each subsequent key is a completed tile with the original reservation revision, worker lane and encoded pixels. The guest commits after collecting at least 16 tiles or reaching the end. It reads the next group of up to 32 tiles from the committed Space.
4. The live renderer packs whole rows into 1,435-byte request bodies, oldest first and then largest that fits. Recovery packs rows in journal order. The [parent Station](../net/space-service.c) stages the fragments in memory. Only the last fragment opens a transaction. The Station checks every original reservation against its current pool and revision, publishes the winners together and returns an individual receipt for each row. The lane records provenance. A late worker cannot displace a newer winner.

The children are independently mountable, durable Station Spaces. Each contains just the results in its projection. The render inputs remain in the parent. The lane views are temporary. This implementation supports two named guest pools per image and one level of persistent children. Disjoint accepted tiles [give the same pixels in either gather order](model/Tickets.lean). Overlapping edits would need a conflict rule.

### Reopen a child Space

Use a saved run directory printed by the app or under `~/Library/Application Support/Cadet/Images`. Run these commands from the checkout after building the Mac app. Stop any guest that still owns the disk first.

```sh
parent=.cadet/m-EXAMPLE
./fnl linda/projection.fnl --list "$parent"
child="$parent/projections/LOCAL_ID"
./fnl linda/projection.fnl "$child"
./fnl linda/projection.fnl "$child" --merge "$parent"
```

Replace `LOCAL_ID` with the local ID from the first command. Add a key such as `tuple-54` to the third command to inspect that tile if present. The list comes from the parent guest's durable directory even if the viewer never saved `Workers.json`. Each child has its own random ID, independent revision sequence and private 1 MiB `shared.raw`. The remote child's directory is `~/.cadet-worker/projections/PEER_ID` on the paired Mac. Leave that disk there for remote recovery. The renderer leaves completed child volumes in place until you remove them. The desktop's **Replay** uses the exported tiles and needs neither child.

The [tool](projections.fnl) boots the child as a Station and reads it over the normal guest Space protocol. Mounting this way is read-only for Space operations. For `--merge`, it also boots the parent and a fresh worker guest. That guest opens the child disk, verifies its identity and lineage, and resends the committed rows over UDP without running any raytracing. Use `--merge` when both volumes are on this Mac.

### Recover a paired worker's tiles

**For a new Both Macs render, leave the child disk on the worker and keep the regular Cadet desktop open.** If you quit Cadet, open it again. When the paired Station becomes reachable, it boots a Keel guest with the saved child. The laptop may already have reassigned some of its tickets. Every row still needs its original reservation to win.

The [desktop helper](reconnect.fnl) checks the app's Images directory at launch and after a render. While jobs are pending it retries with delays from one to 30 seconds. A busy image waits its turn. With no work it sleeps on the desktop pipe. No listening port on the laptop or login daemon is required. Automatic recovery pauses when the desktop closes or the [Station app](#pair-a-worker-station) quits. A pending job survives both.

A small [native SPARK actor](reconcile.adb) runs in the worker guest at EL0. It has two mailbox pages and a finite CPU grant. The [dispatcher](farm.adb) grants no rendering arena or device and permits only open and fetch operations on the SQLite journal. The actor checks the parent's directory over UDP, reads sealed rows in groups of up to 32 and submits the original reservations. A `staged` reply means only that a fragment arrived. If the parent loses its staging area and asks for a retry, the actor can restart one group once per boot. It requires a final receipt for each row. The parent guest decides which tickets still belong to this child. No kernel changes are involved.

The two hosts keep small [delivery records](delivery.fnl) next to their disks. The worker records the parent and child before signalling readiness. The laptop saves the same IDs and paired host in `peer.pending` before giving the go-ahead. These files contain no pixels. The parent guest checks the registered child and each ticket's owner and revision. The worker guest checks its disk's identity and parent.

- After receiving all the outcomes the laptop saves `peer.receipt` and acknowledges the exact child. The worker records settlement before confirming it. Only then can the laptop remove `peer.pending`.
- If the acknowledgement goes missing, the same rows can arrive again. Even if only the last confirmation goes missing, the next connection asks the guest for fresh receipts. An old settlement record alone cannot clear a pending delivery.
- The guest updates the parent Space. Recovery does not schedule unfinished reservations, regenerate exported files or reopen a viewer. Missing disks, broken pairings and mismatched identities require attention. The pending record stays in place.

**Older images and command-line runs.** Earlier builds did not save the pairing with the image. Use the manual command for those runs or for an image outside the desktop's Images directory. Stop any run that still owns the parent disk. In the checkout, set `parent` to the **laptop's image directory** and use the original [paired worker](#pair-a-worker-station).

```sh
parent=.cadet/m-EXAMPLE
./fnl linda/workers.fnl status stud1.local
./fnl linda/projection.fnl --remote stud1.local "$parent"
```

Check for `permitVersion` 4 and `mergeVersion` 2 in the status reply. With a matching app you can also run this from `Cadet.app/Contents/Resources` using `../MacOS/host-fnl` in place of `./fnl` and an absolute parent path.

1. A fresh Station guest opens the parent and looks up its registered `peer` child. The paired service takes a Space ID. It accepts no disk path from the laptop.
2. The service retires its blank standby and boots a new Keel guest with the saved disk under an exclusive lock. Its SQLite actor checks the child, parent and pool. The SPARK replay actor reads the committed tiles with their original reservation revisions. This works even if the viewer never exported a file.
3. The laptop initiates the UDP path. Authenticated datagrams carry the guest frames over the LAN, including tile proposals and per-row receipts. Paired TCP handles setup and the final report. Allow ephemeral UDP ports between these Macs. The worker disk stays on its Mac.
4. Read the receipt. Only `stored` advances the parent revision. `duplicates` were already accepted and `superseded` lost their reservation. If the connection drops or the final receipt is lost, repeat the same command. This manual command makes a single attempt. The service prepares a new standby afterward.

Run the [two-Mac tests](check-peer-replay.fnl) from a built checkout with an idle worker. The temporary parents are removed afterward. Each test child occupies 1 MiB on the worker.

```sh
./fnl linda/check-peer-replay.fnl stud1.local --auto
./fnl linda/check-peer-replay.fnl stud1.local --auto --app
```

The first test interrupts two publications, keeps one parent busy and drops the acknowledgement of a successful merge. It checks that the helper retries both, preserves the laptop's replacement pixels and resolves a lost settlement confirmation. The second uses the signed desktop's startup path with a temporary Images directory.

The manual test first checks that a valid host permit and an unpaired guest produce a refusal with an unchanged parent. Then the client broke the connection as the first merge left the guest. After one ticket changed hands, the remote guest recovered 15 tiles and the parent advanced from 274 to 289. A second reboot returned 15 duplicates, rejected the same displaced tile and left revision 289 intact. Both replays charged zero renderer time. Storage, networking and coordination still use CPU. Run `./fnl linda/check-peer-replay.fnl stud1.local` to repeat this with a temporary parent.

A crash can lose an uncommitted local group. It can also leave completed rows with no parent receipt. Replaying the child recovers the latter. Rows with an existing winning receipt return as duplicates. Rows reassigned or finished by someone else are counted as superseded. The [crash test](check-projection.fnl) exercises both outcomes. Replay does not schedule missing tiles. The benchmark's existing recovery policy still handles abandoned reservations while the survivor is running.

### Upgrade one worker Station

The laptop can keep serving a parent image Space while its paired worker restarts. Try the rehearsal first with an idle worker and a built checkout. It uses disposable image data and leaves the installed kernel alone.

```sh
./fnl linda/check-peer-replay.fnl stud1.local --live
```

The test interrupts a publication after the worker saves 16 tiles. A local client takes over one ticket and publishes its replacement. The reconnect helper attaches to the existing laptop guest. It checks the parent Space and boot ID, including when it opens the route. If the owner changes, the pending record stays on disk. The worker's SPARK actor replays the saved rows over UDP. The parent decides which results still count.

**The next command replaces the installed worker kernel.** It targets the tested Apple silicon Preview 6 kernel and requires an idle, paired 34-CPU Station in `~/Applications`, noninteractive SSH and a current `./mac/board.sh` build. Keep other clients off that worker during maintenance. The status check does not reserve it against a new job.

```sh
./fnl linda/check-peer-replay.fnl stud1.local --upgrade
```

The [controller](roll.fnl) audits the local privileged link. The [Mac adapter](../mac/roll-station.sh) stages a copy of the worker app, replaces the first 128 KiB of `paired.img`, signs the bundle locally and compares the remaining bytes and VM helper with the originals. It quits the Station between jobs and opens the updated app. Preview 6 needs a new worker VM. The [desktop warm handoff](../mac/WARM.md) is a separate experiment.

The controller attempts to restore the previous app if restart or recovery checks fail. Keep the printed `~/.cadet-worker/upgrade-…/previous.app` backup. A controller crash or a lost SSH connection can require manual restoration. The update leaves the identity and projection disks in place. SSH handles maintenance only. The normal paired connection handles rejoin.

On the two-Mac upgrade run the laptop committed revisions 274 and 275 while the worker was offline. Its boot ID and VM process stayed the same. With the same Station identity and a new instance, the worker recovered 15 tiles and the parent rejected the displaced tile. A repeated delivery returned 15 duplicates and one superseded ticket. The revision stayed at 290. Both replays used zero renderer time. This tests saved image projections. Other kinds of Space need their own reconciliation rules.

### Persistent projection timings

The same signed app ran both policies on eight workers here and 32 on `stud1.local`. Both versions include the live native viewer, 217 spheres per panel, 256 samples per pixel, the observer disconnect and catch-up. Timing starts at GO, after boot, snapshot verification and any child registration, and ends before offline export. Parent commit counts below cover results only. Each newly accepted tile still advances the parent by one revision.

| Projection | Seconds in pair order | Median | Median result packets | Median parent commits |
| --- | --- | ---: | ---: | ---: |
| In memory, one commit per packet | 1.971, 1.747, 1.744, 1.752 | 1.7495 s | 96 | 96 |
| Guest SQLite, grouped merge | 1.591, 1.639, 1.529, 1.693 | 1.615 s | 102 | 10 |

All eight renders matched the reference at all 307,200 pixels, with all 40 workers contributing to both panels. The persistent path took 7.7% less time at the median and won all four pairs. It cut parent result commits by about 90% while sending six more packets at the median. The peer still waited a median 1.277 s in Station exchanges, overlapping computation. Each guest has one outstanding exchange. Gathering reduces commit frequency and also makes the viewer receive results in larger bursts.

This is a small LAN experiment. A separate three-run trial of the persistent path took 3.910, 2.026 and 2.012 s. The slowest run included 3.134 s in peer exchanges. The interleaved test reduces drift between versions but does not establish a fixed speedup or isolate the cost of SQLite from that of batching.

To reproduce, set `CADET_TEST_PEER=stud1.local` and `CADET_IMAGE_DIR="$PWD/.cadet"` in the environment. Run `build/mac/Cadet.app/Contents/MacOS/Cadet --farm-test --orbit --orrery`. Add `--volatile` for the previous in-memory policy. We ran four pairs, reversing order every pair. Verify the printed directories with `./fnl linda/check-orbit.fnl --orrery LOCAL8 PAIRED40`. Inspect `Workers.json` for each child ID, packet count, merge count and trace. The [Fennel fault test](check-projection.fnl) runs separately with `./fnl linda/check-projection.fnl`.

### Earlier experiment with independent lanes

**40-worker comparison.** Three consecutive desktop runs per version on the same two Macs, 217 spheres per panel, 256 samples per pixel. Timing starts at GO and includes the independent observer disconnecting and catching up. Boot, seeding, the initial snapshot and offline export are excluded. Each run matched the eight-worker reference at all 307,200 pixels and finished at revision 755.

| Scheduling and publication | Seconds per run | Median | Median publication packets |
| --- | --- | ---: | ---: |
| Waves, two banks (b87c4d5) | 1.992, 1.922, 1.892 | 1.922 s | 111 |
| Independent lanes, queue order | 2.021, 1.888, 1.876 | 1.888 s | 105 |
| Independent lanes, packed gather | 1.923, 1.771, 1.668 | 1.771 s | 95 |

The final median dropped 151 ms (7.9%, or 1.09× throughput). The ranges overlap. A separate packaged verification run took 2.028 s with 96 packets while host checks were running. Removing the barriers alone saved only 34 ms at the median. The change in scheduling is easier to see in the traces. Across the three runs, 581 of 600 repeat assignments started while another tile on that guest was still running, up from zero. In the median run 179 of 200 overlapped a sibling sharing the same page.

In that run the laptop rendered 48 tiles and the peer rendered 192. Each guest had just one outstanding Station exchange. A blocked exchange or a full snapshot pool can still delay dispatch. The last local tile finished at 1.234 s and the guest reported completion at 1.631 s. On the peer those times were 1.106 and 1.519 s. These gaps include draining publications and coordination. Guest clocks start separately. The 1.506 s the peer spent in exchanges includes ongoing rendering.

Run the paired `--orrery` comparison below. With directories from the wave build and this build, `./fnl linda/check-refill.fnl BEFORE AFTER` counts a refill only if another tile began before the previous finish and ended after the next start, using strict comparisons in 100 µs bins.

### Earlier experiment with overlapping publication

**The full desktop run took 2.010 s at the median**, down from 3.384 s (1.68× faster). These are three consecutive runs per build on the same two Macs, with 8 + 32 workers, both full-sampling panels and a live native viewer. The timer runs from the start signal through independent observer disconnect and catch-up. VM startup, creating the scene, the initial snapshot and offline export are outside it. Every run matched the eight-worker reference at all 307,200 pixels. The earlier eight-worker desktop took 7.443 s with the original publisher.

| Guest publication policy | Seconds per run | Median | Median paint packets for 240 tiles | Median peer exchange time |
| --- | --- | ---: | ---: | ---: |
| Original, last group carried forward | 3.350, 3.438, 3.384 | 3.384 s | 240 | 3.133 s |
| Two banks, original encoding | 3.320, 4.576, 2.930 | 3.320 s | 238 | 3.086 s |
| Two banks and palette deltas | 1.800, 2.010, 2.072 | 2.010 s | 112 | 1.700 s |

The small change with buffering alone is within the run-to-run variation. The larger improvement came when more tiles could share a transaction. In the 2.010 s run the peer published 192 tiles in 85 requests. Its Station exchanges took 1.789 s in aggregate, including 1.158 s spent sending earlier results while at least one later worker was active. The native window closed at 20 tiles and reopened at 43. The Station advanced from revision 436 to 526 while the independent observer was disconnected and both readers ended at 755.

The [SPARK codec](../net/paint_codec.adb) exploits small changes between consecutive palette indices. For each tile the guest chooses the shorter of palette deltas and the original run encoding. The Station decodes before deciding whether a receipt is a duplicate. The SQLite value, desktop palette, individual revisions and saved image format are unchanged. One request is still in flight per guest. Each request includes the round trip through both guest network stacks and a serialized Station transaction. Exchange times can overlap worker time and must not be added to it.

To reproduce from a built checkout, run the commands below and pass the three printed image directories in order. The command line supplies the frozen values directly. The desktop menu additionally exercises scene creation and fork selection.

```sh
./fnl linda/image.fnl --scene 2_8_10_8 --open --test
./fnl linda/image.fnl stud1.local --scene 2_8_10_8 --open --test
./fnl linda/image.fnl --scene 2_8_6_8
./fnl linda/check-orbit.fnl .cadet/m-LOCAL .cadet/m-PAIRED .cadet/m-EDITED
```

For the object comparison, `mac/check.sh` runs the packaged app with `--farm-test --orbit` and again with `--fourth` appended. To check a paired run too, repeat the latter with `CADET_TEST_PEER=stud1.local`. Run `./fnl linda/check-orbit.fnl RELIT8 --objects FOURTH8 FOURTH40` with the printed directories. An optional final directory compares a saved eight-worker Preview 5 lighting render.

To compare large scenes use `--farm-test --orbit --orrery` locally and with `CADET_TEST_PEER=stud1.local`, then `./fnl linda/check-orbit.fnl --orrery LOCAL PAIRED` with the corresponding directories.

After `./mac/build.sh`, use a completed image directory to repeat the comparison. Only this developer benchmark uses SSH to stage a temporary second guest. It leaves the paired worker running. Omit the hostname to check the laptop's 48 assigned tiles alone.

```sh
./linda/ray-trial.sh
./fnl linda/ray-trial.fnl .cadet/m-PAIRED stud1.local
./fnl linda/image.fnl --scene "$(./fnl linda/bvh-edges.fnl)"
./fnl linda/ray-trial.fnl .cadet/m-EDGE stud1.local
```

Use the directory printed by the third command for `m-EDGE`. That scene exercises the first split, a full 256-object tree, tangent and near-tangent rays, coincident surfaces and the limits of the coordinate encoding.

The same `--reopen` command below recovers either kind of image using only the private Station disk.

## Live image Space

Choose **Spaces → Paint Mandelbrot…** in the [native desktop](../mac/README.md#watch-a-mandelbrot-space). Pick **This Mac** to run eight workers, or **Both Macs** to add 32 on the [paired Station](#pair-a-worker-station). Desktop runs save to `~/Library/Application Support/Cadet/Images/m-XXXXXXXX/`. The commands below do the same thing from a checkout and save under `.cadet/`.

```sh
./mac/build.sh
./fnl linda/image.fnl --open
./fnl linda/image.fnl stud1.local --open
```

Choose one of the last two commands. The [native Cadet desktop](../mac/README.md#watch-a-mandelbrot-space) opens after the workers check their starting snapshot. The desk, 10-vCPU local worker guest, optional 34-vCPU remote worker guest, private four-vCPU Station and independent four-vCPU observer all run on Apple Virtualization. Each worker guest reserves two CPUs for support tasks. The [Mac helper](../mac/node.inc) bridges Ethernet frames, and vsock carries control messages. The [guest Station](../net/space-service.c) decides which claims and publications commit. Both workers and the Station use their own guest network actors. **Show workers** colors the tiles by host and labels the worker lanes. Select a tile for its ticket and revision. The slider lets you look back. **Latest** catches up. Use **Replay** to slow down the display or **Worker timeline** to view the actual intervals.

For a command-line run, leave the terminal running. Close the image window and reopen it from **Spaces → mandelbrot → Open**. Inspect `(c.info :mandelbrot)` at the temporary desktop prompt. After completion open `Mandelbrot.tiles` with **Spaces → Open saved image…** for offline replay. The same directory contains `image.png`, `replay.gif` and a standalone `index.html`. Replay uses evenly spaced frames from saved data and starts no workers. Drag a rectangle in a live or saved native window, then choose **This Mac** or **Both Macs** to render that region into a new Space. Its `image` key carries a viewport. Each axis uses 2²⁴ units for the full field. The minimum span is 2¹⁴ units (1,024×). An older document without coordinates covers the original field. Both Fennel coordinators read the same layout from revision 241 and supply it to the SPARK painters. Reopening from the volume uses those saved coordinates. Use `--web` instead of `--open` for the optional browser viewer.

**Where is the Space?** The guest SQLite actor owns the Space on `shared.raw` inside the run directory. `sponsors.raw` holds the private guest ledger. Keep the directory together. The `image` key describes the canvas, tile size, layout and palette. Each `tuple-N` starts as a rectangle request, becomes a claim and ends as a Linda tuple `[:pixels index data]` containing 1,280 palette indices. The index starts at zero in the top left. Each accepted tile gets its own revision and receipt. A single SQLite transaction commits the winners in one packet. The Mac applies the palette.

After the command exits, use the printed path in place of the example below. This boots the saved Station and a fresh observer without any workers. It regenerates the viewer from the Space and works without the second Mac.

```sh
./fnl linda/image.fnl --reopen .cadet/m-XXXXXXXX --open

# For a run started from the desktop
export CADET_IMAGE_DIR="$HOME/Library/Application Support/Cadet/Images"
./fnl linda/image.fnl --reopen "$CADET_IMAGE_DIR/m-XXXXXXXX" --open
```

The native desktop reads the Space with its own network actors. An [independent observer](image.fnl) creates the exports through a separate Keel guest, even if you quit the app. It starts just before the layout revision and follows revisions, including any results that arrived during the read. This works because completed tickets in this Space are immutable. Neither observer participates in claiming or accepting work. The [Station](../net/space-service.c) serializes individual commits. The worker guests submit independently through their own network actors.

The 640 × 480 image contains 240 tiles of 32 × 40 pixels. Each [SPARK worker](tiles.adb) averages an 8 × 8 sample grid per pixel. Guest Fennel starts with expensive central tiles, then distributes the rest across the canvas. As in Orbit, each lane can be collected and refilled individually. The guest can pack a group of 32 committed tiles while the remaining snapshot slots accept new results. A run of five or more equal pixels takes four characters. Even incompressible data fits in one request. The Station expands each row before checking the ticket. Both observers still read individual uncompressed tiles in revision order. Several can appear in one screen refresh.

**Where does the time go?** Each worker guest still has one outstanding Station exchange and can still wait on publication while the rest of the guest finishes painting. The 240 results cost less arithmetic than the checksum benchmark. A detailed region can keep more workers busy.

Before the two-bank pipeline, three runs per version of `./fnl linda/image.fnl stud1.local --open --test` gave these medians on the same two Macs. This measures from the start signal through the independent observer, including its deliberate disconnect and reboot. Guest boot and seeding precede the timer. The change includes compression, batching, earlier page release and a faster display refresh.

| Full image, 240 tiles | Before | Batched |
| --- | ---: | ---: |
| Pixel publication packets | 240 | 85 |
| End to end | 2.309 s | 1.717 s |
| Mean local overlap | 2.31 | 2.87 |
| Mean remote overlap | 2.03 | 3.06 |
| Remote time in Station exchanges | 2.094 s | 1.435 s |

Both versions reached peaks of eight here and 32 on the peer. A separate 8× render in the app averaged 5.59 here and 15.77 on the peer. It needed 50 pixel publication packets. This is a different workload, so compare the two full images to measure the improvement.

Overlap counts elapsed worker intervals, including any preemption. The chart uses the two guests’ separate starting points. It cannot prove physical core occupancy or simultaneous execution across hosts.

The [timing export](activity.fnl) saves paint exchange intervals with outstanding workers in `Workers.json` as `spans`. Each entry gives the number of tiles collected before the exchange, then the exchange start and end in 100 µs bins from that guest's start. The `hidden` field counts seconds in the intersection of those exchanges with the union of uncollected worker lifetimes. This is a lower bound on elapsed overlap, including any preemption. The clocks on the two Macs are independent.

The [timing export](activity.fnl) cross-checks the 100 µs timestamps, ticket indices and lanes against the image owners. It counts only complete time bins for the reported overlap. `Workers.json` is optional, local metadata. Rebooting the image Station recovers the pixels without regenerating the original timing measurements.

Add `--test` to the live command to shut down the export observer guest after 24 results, check progress while detached and reconnect from scratch. With `--open` the test also closes and reopens the native window, verifies the Fennel mount, compares the two projections byte for byte and quits the test desktop. To check every pixel independently after a run, generate the slower reference once, then pass the saved directory to the test.

```sh
./fnl linda/reference.fnl --image > build/linda/farm/image-oracle
./fnl linda/check-image.fnl .cadet/m-XXXXXXXX

# Same 8× view as a drag from (260,180) to (340,240)
./fnl linda/image.fnl stud1.local --view 6815744_6291456_2097152 --open
./fnl linda/reference.fnl --image 6815744_6291456_2097152 > build/linda/farm/zoom-oracle
./fnl linda/check-image.fnl .cadet/m-XXXXXXXX build/linda/farm/zoom-oracle
```

The reference plays no part in the live display. See [verification and isolation limits](../VERIFICATION.md#live-image-space).

## See the Mandelbrot

For the older checksum benchmark, after either guest fault run, render the picture and replay the completed tickets in order. The first command computes the 44 million pixels once on the Mac and writes an 84 MiB cache in the build directory.

```sh
./fnl linda/reference.fnl --farm --raster
./fnl linda/render-farm.fnl loss
open build/linda/farm/loss.html
```

For the other experiment, substitute `disconnect` for `loss` in the last two commands. The HTML is self-contained. Pick **Before takeover** to see the missing rows, then **Replay**. Select a square to highlight that ticket's 24 interleaved rows. The replay uses actual completion revisions with evenly spaced playback. The Space stores stripe sums, so the [renderer](render-farm.fnl) checks every reconstructed stripe against its guest sum before writing `build/linda/farm/mandelbrot.png`. Neither rendering nor verification is timed.

## Scope and checks

[The library](tuples.fnl) implements a subset of [Linda's tuple operations](https://lindaspaces.com/book/chap3.html). There is no process-generating `eval`. It scans a small Space and matches fixed-length vectors of integers and word tokens with optional hyphens within the normal 240-character encoded value limit. Only a guarded rectangle finish admits the larger fixed pixel payload. Reserve keys of the form `tuple-1` for the library. On the warehouse Station, `order-<generation>-<sale>` and its `dispatch-` record are managed. Use `jobs`, `inspect` and `reserve` to work with those orders. Match order is unspecified. Use `(c.compact :main)` if the practice journal's eight-event tail fills.

The wait queue belongs to one open handle in one hosted Fennel process. If all tasks are waiting, the run reports a missing producer. In the guest test, matching and packing still run in hosted Fennel. Guest storage and network actors handle the forks, UDP and the authoritative commit. Keel has no tuple operations.

Run `./spaces/repl.sh --fresh linda/check.fnl` for duplicate tickets, type matching, compaction, competing waiters and stale claims. The [Station revision checks](../net/space_guard.ads), [TLA+ model](../net/model/Shared.tla) and [Lean theorem](../net/model/Shared.lean) address stale writes to a serialized parent. They do not prove the Fennel scheduler, matching or completion of a packing job.
