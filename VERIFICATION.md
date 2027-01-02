# Keel model verification

Run [check-models.sh](check-models.sh) from keel-spark to check the Lean sources and run the TLA+ suites under each experiment's model directory. The script uses the cached JRE, TLC and Lean under build/caps/tools. Set JAVA, TLA_JAR and LEAN to absolute paths to use external tools.

To save the combined output at the local link below, run these commands from the repository root. The script also writes one log per suite and Lean file under `build/verification/`. A fresh checkout contains the model sources. The reports and screenshots linked throughout the guides are generated locally.

```sh
mkdir -p build/verification
./check-models.sh >build/verification/current-models.log 2>&1
```

The latest full run completed **73 TLA+ models across 25 suites** and found **279 expected counterexamples** in deliberately broken variants. All **30 Lean files** checked. Of 110 results queried with `#print axioms`, 97 reported no dependencies, 12 used only propositional extensionality (`propext`), and `Keel.Device.applePool` also used `Classical.choice` and `Quot.sound`. See the [local run summary](build/verification/current-models.log). Each result applies to the design and assumptions of that model.

## Shipping retries

**At most one carrier acceptance per Station Space and completed ticket key.** A fresh dispatch inserts one immutable manifest row. Its revision doubles as the receipt. The [Station SQLite adapter](net/space-service.c) reads the finished ticket and manifest in the same write transaction and uses a plain insert for dispatch. A duplicate only reads the prior tracking number. The separate crash build pauses immediately after commit, before constructing the reply.

- GNATprove discharged the postcondition of [Space_Guard.Ship](net/space_guard.ads). Both acceptance and replay require a matching packed result, holder and completion revision. Fresh dispatch requires an absent manifest record and room for a strictly newer revision. A duplicate requires a matching existing record.
- [Lean](linda/model/Shipments.lean) proves exact receipt recovery, rejection of changed requests and zero further dispatches for an arbitrary finite sequence of retries against a saved row. The three results reported no axiom dependencies.
- [TLA+](linda/model/Shipments.tla) explored 18 states for one order, two clients and two payloads. The model allows lost replies and crashes. Splitting the effect from receipt storage, forgetting a dispatch on reboot, trusting a changed destination, dispatching on replay and returning a different tracking number each produced a counterexample.

[Run the crash experiment](linda/README.md#ship-once-after-a-crash) and use the focused checks below. The formal results assume a single serialized authority and durable storage. They do not prove the SQLite transaction implementation, input parsing, C comparisons, transport, eventual delivery or any external carrier's behavior. Only insertion in this simulated manifest counts as dispatch.

## Native Linda workers

**Each tile has one accepted result even when two machines compute it.** The [two-host run](linda/README.md#native-workers-on-two-macs) uses the same Station guard, Lean fencing and terminal-state theorems, and TLA+ ticket model described below. A local timeout proposes a move of one observed revision. The serialized Station determines the winner. The test retains the emitted UDP frame across a real worker guest kill and delivers it after recomputation. It checks the final cursor as well as all six results.

The [240-tile benchmark](linda/README.md#forty-workers-and-240-tiles) proposes claims from a cached snapshot. A cached candidate carries no execution authority. The same ticket guard checks each revision at the Station. The healthy test checks 240 distinct results against an independent reference and the exact final revision of 720. Every successful transfer adds one more revision. The [recovery test](linda/check-recovery.fnl) also checks a stale competitor and an exact replay from one cached candidate.

GNATprove discharged 132 checks for [Tiles](linda/tiles.ads), including runtime bounds for both rasters, termination and preservation of the existing request prefix when extending a packet. A separate focused run discharged 328 checks for the [farm dispatcher](linda/farm.adb), [shared EL0 launch routine](display/initial/launch.adb) and [network owner](net/initial/network.adb), including initialization, array bounds, division and the 38–1,472 byte exchange contract. The dispatcher relies on the kernel call and timer interfaces. Overlap, correct CPU assignment and the timing measurements are experimental observations. The [user-mode adapter](net/client-service.c) enforces the input length precondition. Reproduce after `./linda/build.sh` with the following commands.

```sh
. ./env.sh
gnatprove -Plinda/tiles.gpr -j2 --mode=all --checks-as-errors=on --report=all --level=2 -U
gnatprove -Plinda/farm.gpr -j2 --mode=all --checks-as-errors=on --report=all --level=2 -u farm.adb launch.adb network.adb
./fnl linda/reference.fnl
./fnl linda/reference.fnl --farm | cmp - linda/farm-sums.txt
```

The guest coordinator has one outstanding request at a time. The dispatcher checks the sequence at each blocking handoff and enforces one live child per lane. Whole waves remain in the checksum control. Image workers can be collected and replaced individually. These are implementation checks. The [Fennel policy](linda/coordinator.fnl) is trusted to submit only successfully reserved work. The Station still checks every publication against the current holder and revision. The ticket models below cover that authority, independently of where the policy runs. The guest benchmark checks packet counts, worker identities, terminal revisions and tile values. The [crash tests](linda/README.md#losing-a-batch) give only the remote worker guest a split-publication test setting. The survivor receives no host instruction after start and reports the IDs it moved. The harness verifies those IDs, the final owners, every sum and the exact cursor. In the delayed-frame case all 16 old results must return `closed` without advancing the cursor. [A scripted test](linda/check-coordinator.fnl) also races progress against the guest timeout, scan and move transaction.

The timer indicates a possible failure. **Only a successful move at the exact observed revision authorizes a replacement.** The fixed workload has one recovery coordinator. Its completion test assumes a fresh Space, one claim per key, one final result and no unrelated writes. The private Station boot profile authorizes up to 16 extra renewal transactions through the existing bookkeeper. It cannot renew an unspent grant. Run the focused checks with `./fnl linda/check-coordinator.fnl` and `gnatprove -Pnet/net.gpr -j2 --mode=all --checks-as-errors=on --report=all --level=2 -u space_guard.ads station_grants.adb` after sourcing the build environment.

GNATprove does not cover the Lua VM, its [user-mode adapter](linda/vm.c), the policy or the mailbox protocol as a whole. The kernel image compared byte for byte equal before and after this experiment. The privileged link check reported three Ada units, two assembly units and zero C units.

The [serial reference](linda/reference.fnl) checks the fixed workload experimentally. The proof does not establish numerical equivalence, the C ABI, progress under network loss, peer honesty or a timing bound.

### Live image Space

**Orbit** reuses this ticket protocol. The [raytracer](linda/rays.adb) has checked arithmetic, bounded loops, lane packing and palette indices. GNATprove checks all 21 reported entities in Rays without assumed assertions, including the median split, box arithmetic, reciprocal and iterative traversal. This covers run-time checks. It leaves optical accuracy, equivalence to a linear scan and the behavior of the C adapters and hosted coordinators outside the proof.

The rendering invariant is that pruning preserves the nearest visible hit (including the original slot on a tie) and the presence of any shadow blocker. The [matched benchmark](linda/ray-trial.fnl) compares the two guest implementations word for word, then compares each decoded tile to the Station image. Three 40-worker trials matched all 307,200 pixels of the full-sampling orrery. A second [scene](linda/bvh-edges.fnl) matched with five and 256 spheres, including a tangent at the center column and coincident surfaces. These are differential tests. The ticket and batch models still concern ownership and publication.

[The comparison test](linda/check-orbit.fnl) checked all 307,200 indices across local and two-Mac runs, participation by all 40 workers in both panels and an unchanged parent half after a fork-only edit. Rebooting the image Station reproduced the entire document, including its layout, receipts and pixels. [The packaged tests](mac/check.sh) verify that the scene fork, light, new sphere, independent material edit and removal of every link survive a separate desktop reboot. The fourth sphere changed 5,514 of 153,600 fork pixels and zero parent pixels. The linked starter reproduced every Preview 5 pixel. [Boundary tests](linda/check-workers.fnl) cover full and empty lists, malformed counts, canonical integers and the largest packed sphere. The invariant for paged scenes is that a guest accepts one complete, ordered snapshot before releasing work. [The guest reader test](linda/check-coordinator.fnl) exercises split panels, a changed revision, an incorrect key and a short final page. An end-to-end 256-per-panel test with only the last sphere's material changed rendered distinct silver and brass spheres. The 217-sphere paired image matched every local pixel and reopened byte for byte from the Station disk. [Render measurements](linda/README.md#orbit) exclude scene setup.

The renderer trusts the desktop to resolve names and freeze the intended objects. The guest checks lengths and numeric bounds independently. The EL0 owner retains write access to both scene pages and maps only one read-only for each tile. Snapshot selection and publication order are tested at runtime. The SPARK results cover the selected Ada code, including bounds in the decoder and renderer. The Lean and TLA+ results below concern ticket authority and commit semantics.

**A rectangle has one final value, tied to its ticket, revision and worker.** The [image run](linda/README.md#live-image-space) uses the same SPARK ticket guard and the same Lean and TLA+ fencing rules as the checksum run. Each terminal value holds 1,280 palette indices. The [Station tests](linda/check-batches.fnl) check length, key, revision, displaced holder, exact retry, changed retry and a full read. The observer can advance through a changing head because this workload has a fixed layout at revision 241 and retains each finished tile unchanged. This cursor cannot provide a consistent snapshot of arbitrary mutable keys.

[Paint](linda/tiles.adb) packs ten six-bit samples per word into a 1 KiB lane. The dispatcher grants one existing writable page per group of four trusted user-mode workers for their output. The mapping isolates groups, but a writer can address all four lanes on its page. Workers have a one-second CPU grant each and receive no device capability. The [SPARK dispatcher](linda/farm.adb) checks for a free lane, waits for that child's exit and requires its result to be copied before another dispatch to the same lane. GNATprove checks that Pixel_Address selects a word inside the 1 KiB slice given the role and word index. This relies on the trusted renderer using those addresses and the store primitive writing one word. There is no hardware boundary between siblings. The EL0 Lua adapter encodes each released lane into one of 64 private slots. In the Apple image path, up to 32 slots hold a committed group during merge and the rest can harvest more tiles. The assembly stores, C adapter and trusted renderer remain part of the assumptions. A run of more than four pixels costs four characters, so its worst case is the original 1,280 characters. The Station expands to exactly 1,280 indices before applying the ordinary ticket checks. A malformed row aborts the transaction. [Regression tests](linda/check-batches.fnl) exercise short and long expansions, rollback, changed retries and the same result in two encodings. GNATprove checks coordinate arithmetic for bounded viewports. It does not prove image equivalence or the release protocol. The GNATprove counts above cover SPARK checks. The page assignment, protocol, C adapters, SQLite, Fennel and browser remain outside the ticket proofs.

The [packaged app check](mac/check.sh) compares the 128 KiB kernel prefixes of all four boot images (desktop, Station, farm and paired worker), checks the signed helpers, runs eight workers with the system-only tool path and compares the [native observer](mac/image.lua) with the independent guest. To exercise the same menu action with a temporary desktop and 32 additional workers, use a [paired worker Station](linda/README.md#pair-a-worker-station) after `./mac/build.sh`.

```sh
./fnl linda/check-workers.fnl
./fnl linda/workers.fnl status stud1.local
mkdir -p .cadet
CADET_TEST_PEER=stud1.local CADET_IMAGE_DIR="$PWD/.cadet" \
    build/mac/Cadet.app/Contents/MacOS/Cadet --farm-test
```

**The paired worker must verify a fresh permit for the requested operation and Space before launching a policy.** The [Station app](mac/worker.m) owns the host pairing file, VM, virtual disks and TCP/UDP carrier. Only its VZ helper has the virtualization entitlement. The build check rejects SSH launchers, host Fennel tools, pairing files and user disks in that app. The [guest](linda/farm.adb) boots the normal four network actors. Its EL0 coordinator calls [Authorize](linda/authorize.adb) before receiving the selected policy ELF. The 32-byte key, session challenges and tag arrive over the trusted local console. The HMAC input includes the mode and the exact parent, plus the child ID when reopening. Only the worker chooses a new projection ID.

- The standalone app's `--check` creates a disposable identity Space, checks that five VZ boots report the same X25519 public key through the bounded public-key slot and requires a sixth guest to reject a corrupted volume. It compares the SPARK implementation to macOS CommonCrypto, accepts the matching permit and rejects a changed parent, child, session or key. GNATprove checks the final equality across all four words of the digest. This does not establish cryptographic strength, constant-time execution or resistance to a malicious host.
- [Admission.tla](linda/model/Admission.tla) explored three states for one saved replay permit, one use and one restart. Omitting any bound field or allowing repeated use produced counterexamples. This model assumes a reliable equality test and distinct sessions. The [Lean ticket theorems](linda/model/Tickets.lean) apply independently at the parent. A valid peer permit gives no authority to publish a displaced ticket.
- The signed desktop and standalone Station on `stud1.local` used 8 + 32 workers with the SSH agent unset and no setup connection. With [mutually authenticated guest records](linda/README.md#encrypted-guest-traffic), the checksum run verified all 240 results in 0.734 s (one run). Orbit published 40 local and 200 remote tiles in 1.706 s including the observer. These are smoke tests. They do not isolate the cost of encryption. The independent observer matched every pixel, owner and revision. After quitting and reopening the Station, the worker reported a different app instance and the same public key. Its replacement guest reopened the child and produced 200 duplicates in seven merges over 76 application exchanges plus one key exchange. The parent stayed at revision 722 and no renderer ran.

**A successful reopen uses the originally enrolled identity.** [Identity.tla](linda/model/Identity.tla) checks 14 states including interrupted staging, exclusive publication, lost unlock access and storage damage. Permitting replacement violates `Stable`. [Lean](linda/model/Tickets.lean) proves `sameIdentity` for arbitrary identifiers given an authenticated record and unlock decision. Both models assume exclusive publication and faithful verification. They abstract away cryptography and physical storage.

- The [C test](net/check-paired.c) runs the guest implementation against a memory device. It checks failed flush, absent grants, missing entropy, wrong unlock, attempt to overwrite, damage to each byte in turn, stable public identity and fresh session entropy. The [Apple check](mac/check.sh) also compiles the portable sources to x86-64 Linux ELF objects. It does not execute them on Linux.
- GNATprove checks [entropy](mac/board/entropy.adb) register access preconditions, the one-page DMA layout assertion, the [launch path](net/initial/network.adb) and [board grants](kernel/initial/regions.adb). The [block project](disk/prove.sh) discharged 130 checks. The proof excludes assembly, hardware, C, macOS, entropy quality, confidentiality and crash durability of the host filesystem.
- After rotating the pair, the signed app and Station verified all 240 checksums on 40 workers. An interrupted batch yielded 15 recovered rows and one superseded ticket. After removing both legacy seed files and restarting the Station, a pre-rotation child returned 200 duplicates in seven merges. The parent remained at revision 722 with zero renders. This tests identity continuity across guest and app restarts on trusted hosts.

**A host permit alone must never authorize a Space request.** The [EL0 transports](net/paired.c) check a fixed [Noise KK](https://noiseprotocol.org/noise.html) handshake. The first message carries no work. The parent confirms a pending session only on its first authenticated request. The [interoperability check](net/check-paired.c) compares both messages, the handshake hash and both directions of transport with the public [Noise-C KK vector](https://github.com/rweather/noise-c/blob/master/tests/vector/noise-c-basic.txt). The Cadet prologue and application record framing are specific to this project. Separate tests cover missing and mismatched peer identities, an invalid reply and an old offer during a live session. The two-Mac test gives a disposable parent no identity while permitting the connection on the real host carrier. It requires refusal after exactly one exchange and an unchanged parent revision.

**A reboot invalidates transport state while durable tickets keep their meaning.** [The record test](net/check-paired.c) links the same C source and pinned Monocypher release as the two UDP actors. It checks every permitted payload length, rejects an invalid tag and counter exhaustion, and models endpoint replacement with delayed packets at matching sequence numbers. The signed build compares both bundled transports with the expected ELFs. [The LAN test](linda/check-peer-replay.fnl) reserves 16 tickets locally and interrupts the second post-start request by frame count. It checks the encrypted envelope and absence of the known parent ID on worker requests. It no longer needs to decode a tile to select the interrupted job. These are functional tests. GNATprove covers the selected SPARK code, excluding the C record layer and library. The protocol has no independent security review.

The safety condition spans two lifetimes. An accepted packet belongs to the current connection and the next expected exchange. A published tile must also match its original ticket, regardless of the connection. [Delivery.tla](linda/model/Delivery.tla) assumes authenticated delivery and models the latter rule across disconnects. The [Lean theorems](linda/model/Tickets.lean) `fenced`, `terminal` and `delayedBatch` cover displaced and completed work. GNATprove checks the SPARK launch and replay paths. [Station.tla](linda/model/Station.tla) checked 161 states with two possible peers, a parent restart, three offers and two requests per session. It assumes authenticated records and distinct session generations. It checks the pin, ordering and separation of pre- and post-reboot sessions. The Lean results `freshSession` and `authenticatedButFenced` show why a record from an earlier session fails and why a valid new session cannot revive a reassigned ticket. The SPARK checks cover bounded startup and public-key transfer. The model assumes correct provisioning and storage of identity material, fresh randomness and the EL0 cryptographic implementation. None of these checks proves the cryptography or protects against a malicious VM host.

The batched image trial delivered all 240 tiles in 86 publication requests. The native window closed at 21 and reopened at 64. All three full-image trials and a separate 8× view matched the independent reference at all 307,200 pixels. Reopening the zoomed Station without workers reproduced the same document including viewport, ID, receipts and pixels. The AppKit test simulates a reverse drag and checks the resulting viewport. The [timings and reference commands](linda/README.md#live-image-space) distinguish the full-field comparison from the more expensive zoom.

An earlier unbatched Apple Virtualization run delivered 112 local and 128 remote rectangles from 40 distinct worker labels in 2.354 seconds. The same worker Station reported a fresh ready guest after the job. The independent observer stopped at 24 tiles. With its VM gone, revision 384 advanced to 482. Its replacement recovered all 240 results at revision 721. The native window closed at 35 tiles and reopened at 77. The test checks the desktop boot ID and NIC interrupts, rejects an edit through Fennel, exercises offline replay and compares the desktop stream byte for byte with the independent observer. A Station reboot reproduced the same Space ID, owners, revisions and pixels without workers. The [reference test](linda/check-image.fnl) checked all 307,200 pixel indices. The [paired channel test](linda/check-workers.fnl) exercises authenticated messages, duplicate and old-session rejection, packet boundaries, overlap arithmetic and timing provenance. It uses the actual channel code with an in-memory transport. The guest emits a bounded timing record per completed tile. GNATprove covers SPARK trace bounds. The C snapshot buffer, TCP transport, host pairing, charts and physical CPU utilization remain outside those proofs. See the [separate checksum timings and fault tests](linda/README.md#measurements).

The Apple board assumes that PSCI CPU identifiers and GIC range-selected wakeups address the same logical CPUs. Tests booted 34 vCPUs and collected full 32-worker waves with checked CPU identities. That tests the assembly boundary on these Macs. The [SPARK checks](mac/prove.sh) include the farm's role and clock preconditions, dispatch and join bounds and pixel packing. The [ticket model](linda/model/Tickets.tla) and [Lean theorems](linda/model/Tickets.lean) concern result authority independently of the VM backend. The trusted Mac controller pins a read-only image view. This does not establish server-enforced read-only authority for an arbitrary client. The controller, UI, local session file, device behavior and hardware timing are outside the proofs.

### Batched tickets

**Each row still requires its own current revision and holder. No decision on a neighboring row authorizes a write.** The [Station adapter](net/space-service.c) stages distinct keys serially, calls the same SPARK guard for each proposal and advances a private cursor only for a fresh write. One SQLite commit makes the accepted set durable. Parsing failures and database errors cancel the transaction. Rejected and duplicate rows consume no revisions.

- [GNATprove](net/space_guard.ads) checks the authorization condition for each transition. A successful write requires a strictly newer revision. The adapter, its transaction boundaries and packet parsing remain trusted user-mode C.
- [Lean](linda/model/Tickets.lean) proves `delayedBatch` for a list of any length. If every proposal is already completed or has been superseded by a newer revision, none can publish a fresh result. For disjoint sets of already accepted pixels, `disjointGather` proves pointwise equality in either merge order. Log revisions can still differ. All five theorems reported no axiom dependencies.
- [TLA+](linda/model/Batches.tla) explored six states for four reserved tickets, two result groups, retries, takeover and a delayed group. Splitting the first commit, accepting old holders and charging a revision for each replay all produced counterexamples. This abstracts transactional storage, models a single move of all remaining keys and assumes the Station survives. The guest can move smaller groups independently. The per-ticket guard applies to each group.
- [Projection.tla](linda/model/Projection.tla) explored 16 states for one two-row projection with an initial dispatch, local seal, two fragments, an acknowledgement and restarts. The launch count must stay fixed after a crash, including one before the first seal. Sending before durable commit, publishing an incomplete group, losing a committed child and allowing dispatch on restart all produce counterexamples. This assumes atomic local commit and models a parent with two winners. The separate batch model covers displaced rows.
- [The recovery test](linda/check-projection.fnl) closes a disposable VM on its first outgoing merge, mounts the child as a Station, reassigns a ticket, checks malformed and misordered fragments, then merges twice after reboot. The displaced result must never publish. All other retries must be duplicates and the second replay must leave the revision unchanged. This checks process loss with working disks. It assumes the host honors flushes.
- [Delivery.tla](linda/model/Delivery.tla) explored 18 states for two sealed tiles, a possible handoff, a dropped reply, durable receipt, settlement and retirement. An unsettled delivery must remain pending. Settlement requires a receipt covering every tile. A displaced row cannot win and duplicate receipt delivery cannot advance the parent. Premature settlement, forgetting a pending job at disconnect, accepting the old owner and counting a retry as a fresh write each produced a counterexample. This abstracts atomic storage and the authenticated channel. It gives no liveness guarantee.
- [The automatic reconnect test](linda/check-peer-replay.fnl) interrupts two children. One ticket is reassigned while held. In the other parent, a local worker finishes the moved ticket before the late merge. A lost close acknowledgement forces a replay, and the local result must still return its exact duplicate receipt. The test restarts the helper with an already settled marker and requires fresh SPARK guest receipts even after settlement. Repeating the delivery must leave the revision unchanged. The signed app also passed the startup case with temporary image directories. The [host records](linda/delivery.fnl) coordinate retries. The guest retains the authority to accept or reject every tile. These tests assume private local directories, working flushes and the original pairing.
- [The paired recovery test](linda/check-peer-replay.fnl) interrupts a worker after it sealed rows and before the first merge reached the parent. Two new worker VMs must reopen the same child. Only the first replay may advance the parent, and neither may win back the moved ticket. Both must report zero renderer launches, moves and renderer charge. The two-Mac run stored 15 rows, fenced one and then left revision 289 unchanged on retry. A separate local replay in the signed app returned 240 duplicates in eight groups at revision 755. The paired test assumes an open Cadet Station app and working network.
- GNATprove discharges the [dispatcher](linda/farm.adb) precondition `not Replaying` at both calls to `Dispatch`. The replay flag comes from the trusted install command. The dispatcher permits only open and fetch requests to the child journal in this mode. The [native replay actor](linda/reconcile.adb) checks the registered child, matches response tags, accepts only a complete receipt list per group, and refuses to finish unless the number of stored, duplicate and superseded outcomes equals the sealed row count. GNATprove checks the bounds, arithmetic and the precondition on `Finish`. The coverage gate checks every body in this unit. Its imported wait and exit calls, shared-page operations, SQLite and transport remain trusted. These proofs do not establish packet semantics or eventual delivery. The local crash test includes a zero-row child and a mixed replay.
- [Farm](linda/farm.adb) gives the SQLite actor its own one-second grant, private image and second disk. The policy writes requests to page 19. The dispatcher and storage actor take turns writing replies on page 18 while the policy sleeps. The dispatcher checks the return sequence. GNATprove checks the SPARK code, including its runtime checks. It does not verify SQL, crash durability, C code, the IPC sequence end to end or the trusted pairing. Worker provenance and child IDs are identifiers, not authentication.
- The [pipeline model](linda/model/Pipeline.tla) explored 250 states with four jobs, two independent lanes and two snapshot slots. Every outstanding row must still refer to its own snapshot, and retirement requires all receipts drained. Overwriting a live slot, releasing the wrong slot or skipping the tail drain each gives a counterexample. The model abstracts copying and acknowledgements. It makes no progress guarantee.
- [The guest coordinator test](linda/check-coordinator.fnl) holds one worker back across several refills, fills the snapshot pool and scripts partial releases, empty polls and a displaced row for 8 and 32 lanes. [The VZ Station test](linda/check-paint.fnl) exercises a mixed packet with a malformed second row and checks rollback, alternate encodings of a duplicate, a changed result, invalid lane numbers, the wrong pool and a gather racing a takeover. GNATprove checks the [SPARK codec](net/paint_codec.ads) for runtime errors and bounded output. Round-trip equivalence is tested by [comparing images](linda/check-orbit.fnl) and remains outside the proof.
- [Guest tests](linda/check-batches.fnl) check rollback, mixed decisions and receipts across reboot. The [40-worker loss tests](linda/README.md#losing-a-batch) check the real guest and relay. These are bounded scenarios. They do not establish failure detection, timely recovery or exactly-once execution.

Run `./fnl linda/check-paint.fnl` after `./mac/build.sh` on Apple silicon. Run `./fnl linda/check-batches.fnl` after `./linda/build.sh`. The focused ticket commands below include the batch model and theorem.

## Recoverable pick tickets

**A ticket can publish at most one final result. Only the current holder at the exact current revision can finish it.** The [Station's user-mode SQLite adapter](net/space-service.c) reads the row, calls [Space_Guard.Ticket](net/space_guard.ads), and commits the new value, receipt and revision in a single transaction. The same key holds the input while assigned and the result after completion. Ordinary merges cannot replace a managed row. A replay reads the last receipt without writing.

- GNATprove discharged the SPARK guard's postcondition. A fresh transition must be legal for the current phase and observed revision, and the next revision must increase without overflowing SQLite's signed range. Accepting a duplicate requires a matching request and payload.
- [Lean](linda/model/Tickets.lean) checks that a newer revision fences an earlier attempt even after the worker name returns, a different holder cannot finish and completion is terminal. Those three results reported no axiom dependencies.
- [TLA+](linda/model/Tickets.tla) explored 41 states for one ticket, two workers, up to four assignments and two results. Losing an acknowledgement leaves committed state intact. Allowing an old finish, stale handoff, wrong worker, reopening, double publication or changed receipt each produced a counterexample.

The [integration test](linda/check-recovery.fnl) kills the first desktop guest, reopens its saved attempt, drops the second worker's completion reply, reboots the disposable Station twice and races a finish against a handoff. See [how to run it](linda/README.md#recover-a-pick-ticket). Run `./net/build.sh` once to generate the network target description. With the model tools above, run the focused checks from this directory.

```sh
. ./env.sh
gnatprove -Pnet/net.gpr -j2 --mode=all --checks-as-errors=on --report=all --level=2 -u space_guard.ads
build/caps/tools/lean/bin/lean linda/model/Tickets.lean
build/caps/tools/lean/bin/lean linda/model/Shipments.lean
./linda/model/check.sh
```

These checks assume a serialized Station with durable, monotone revisions and trusted owner clients. They do not verify SQLite, the C adapter's parsing or comparisons, the Fennel code, delivery, identity or failure detection. An operator decides when to transfer work. The guarantee applies to the named ticket, not physical delivery or writes to unrelated keys.

## Offline warehouse

**Station sales already booked plus outstanding allocations must fit in stock. Every offline sale must fit within its allocation.** A sealed wallet can no longer sell. Closing it replaces the hold with exactly its sold quantity and advances the generation. [Run the guest experiment](warehouse/README.md).

- [GNATprove contracts](warehouse/escrow.ads) cover the [actual SPARK transitions](warehouse/escrow.adb). All 16 escrow checks passed. A sale records its quantity at the sale number and preserves the other lines. Sealing preserves the batch and checks its total. Rejection and replay leave the record unchanged. A duplicate settlement must match the prior batch.
- [Lean](warehouse/model/Widgets.lean) proves the bound for concurrent sales, the exact quantity returned on settlement and rejection of a grant behind a monotone generation floor. The abstract publication step appends one ticket per line. A retry after the epoch advances leaves arbitrary subsequent work intact. These two proofs and the settlement arithmetic use `propext`. The other two report no axiom dependencies.
- [TLA+](warehouse/model/Widgets.tla) explored 2,343 states for four widgets, unit orders, one trusted owner and two grant generations. Crashes preserve committed rows and can lose acknowledgements. The model compares the distinct orders with the booked and unreported sales. Reopening a compacted grant, counting a sale twice, counting a close twice and reclaiming on timeout each gave a counterexample. The Published invariant requires one ticket per settled offline sale. Splitting settlement from ticket creation and creating tickets again on replay both violated it. Ticket handoff and dispatch are checked in [separate models](linda/model/).

Run after the warehouse build, using the model tools above. The counts here are from the warehouse suite separately from the earlier full run.

```sh
. ./env.sh
gnatprove -Pwarehouse/warehouse.gpr -j2 --mode=all --checks-as-errors=on --report=all --level=2 -U
build/caps/tools/lean/bin/lean warehouse/model/Widgets.lean
./warehouse/model/check.sh
```

The models assume serialized transactions on persistent disks without rollback or cloning, a trusted owner relaying only issued grants and sealed summaries, and completion of the previous settlement before requesting the next grant. They do not verify the Fennel owner, C ABI, SQLite, transport, physical fulfillment or eventual recovery. [The crash test](warehouse/check.fnl) exercises the integration, including lost grant and settlement replies. [The integrated test](warehouse/check-orders.fnl) kills the guest with an uncommitted inventory write and again after each durable step through manifest insertion. It verifies the recovered state on guest disks.

## Apple desktop

**Every explicit driver access fits a granted window. Every DMA range offered to vsock fits its 32 KiB pool.** The [initial actor](display/initial/launch.adb) gives the serial actor the Console right and shares one page for messages. [Regions.Descriptor](kernel/initial/regions.ads) checks user permissions and the physical backing of each non-executable pool page. The driver and kernel share [window constants](mmu/console_window.ads). Queue policy stays in [EL0](mac/board/vsock.adb).

| Scope | Evidence |
|---|---|
| CPU | [Services.Serial](display/initial/services.adb) validates each batch count and accesses aligned words inside the shared page. The driver gets an end-of-batch flag. Preconditions on each imported load and store check alignment and the full access width within four MMIO pages or eight pool pages. |
| DMA | Queue bases include space for the full descriptor table, available ring and used ring. Descriptor zero points to a fixed 4-byte event, 16,384-byte receive or at most 3,852-byte transmit buffer. There are no indirect or chained descriptors. Completion lengths and doorbell offsets are checked before indexing. |
| Arithmetic | [Lean](mac/model/Vsock.lean) proves that each byte of every permitted ring and buffer has a CPU alias inside the pool and a guest physical address below 2³². A validated receive cursor stays below the transmit page. Neither theorem uses axioms. |
| Transitions | [TLA+](mac/model/Vsock.tla) explored 24 states with one outstanding descriptor per queue, representative completion lengths and a 16-bit index wrap. Trusting an oversized reply, reposting before drain and using a peer address each broke the intended invariant. |

After `./tools.sh` and `./mac/build.sh`, run the following from this directory. The last two commands use the model tools described above.

```sh
./mac/prove.sh
./mac/check.sh
./mac/model/check.sh
build/caps/tools/lean/bin/lean mac/model/Vsock.lean
```

[The proof script](mac/prove.sh) isolates the Apple results from the reference project's cached analysis. GNATprove discharged **1,870 checks across 30 units** including the entropy and vsock drivers, serial loop, terminal messages and setup of the guest REPL and storage actors, retirement experiment, farm, job admission, image digest, projection reconciliation, tile and raytracing routines, paint codec, benchmark actor, IPC mapping and buffer handoff tests, immutable revisions, revision trees, three-way merges, compaction and desktop handoff. The locally generated report at `build/vz/proof/apple/gnatprove/gnatprove.out` covers all 30 unit bodies and package-level entities. Ten external declarations cover the [assembly primitives](net/initial/mmio.S), including a zero-only use of the doubleword store. Warnings include the final unused replay sequence number, unused wait results, an initial assignment in the test and unused paths on this board. No progress or latency bound is claimed.

[The packaged test](mac/reopen.sh) transfers a 65,536-byte object, verifies it after reboot, rejects a stale execution handle and checks the edited clock's drawing without the compiler. [The build](mac/board.sh) restricts driver imports. The [privileged link guard](kernel/initial/check-link.sh) rejects added or renamed C objects. [Claim](kernel/model/Claim.tla) and [exclusive](kernel/model/Claim.lean) cover dispatch independently. The [Device model](kernel/model/Device.tla) concerns the separately pinned interrupt device and does not prove vsock confinement.

**Trust boundary.** These are source-level bounds for this driver with its grant valid throughout the boot. They assume correct compiler output, assembly accesses, page translation, coherent memory, the guest ABI and a VirtIO device that honors reset, ring ownership and descriptor bounds. Lean and TLC check separate models. There is no guest IOMMU enforcing the pool against arbitrary replacement code. The proofs do not cover the host, device implementation, general DMA revocation, disk firmware or power-loss behavior.

### Driver retirement on Apple VZ

**An execution ending does not release its device's buffers.** On the tested macOS 27.2 SDK, [Apple's VM configuration](https://developer.apple.com/documentation/virtualization/vzvirtualmachineconfiguration) and [built-in socket configuration](https://developer.apple.com/documentation/virtualization/vzvirtiosocketdeviceconfiguration) expose no control for installing guest IOMMU mappings. The actual guest reported `0x5` for feature bits 63–32. Bit 33, `VIRTIO_F_ACCESS_PLATFORM`, was clear. The guest cannot request per-actor hardware DMA translation through this device. This says nothing about the Mac's internal protection of host memory.

Run `./mac/dma-check.sh` after building the app. This boots four CPUs with the same privileged image, a [test initial actor](mac/board/dma_trial.adb), the production vsock object and disposable disks. [The test host](mac/dma-peer.inc) is compiled separately. The [live desktop test](#live-driver-replacement) also exercises automatic restart on the production path.

1. The first driver posts a receive descriptor and deliberately faults. Keel returns the fault to its owner. The owner collects the actor, verifies its stale handle cannot run and observes available index 2 and used index 1. The host delay alone cannot establish this ordering.
2. With no replacement running, the used index advances to 2. The guest verifies descriptor zero, a 52-byte completion and the eight expected payload bytes. This is a late write from a virtual device. The test does not measure a physical bus transaction.
3. The supervisor requests reset. With zero status polls, the pool stays quarantined and retains the old bytes. After observing device status zero, it orders memory accesses, scrubs all 32 KiB and checks every word before creating the next actor. This relies on the [VirtIO reset contract](https://docs.oasis-open.org/virtio/virtio/v1.3/csd01/virtio-v1.3-csd01.html). A nonzero status through the polling limit never permits reuse. Zero polls test the unacknowledged path without simulating a permanently stuck device.
4. The replacement uses guest port 49153. The host keeps port 49152 open and attempts an old write. On this Mac the old socket accepted eight bytes and the guest counted one discarded packet before returning the new challenge. Old packets are dropped before credit or payload processing. The supervisor must issue fresh ports without wrapping or reuse.

[Retire.tla](mac/model/Retire.tla) explored 10 states, including a completion racing reset. Releasing at death, releasing on timeout, skipping the scrub and recycling the port all produced counterexamples. [Lean](mac/model/Vsock.lean) proves that a finite sequence of nonzero statuses cannot authorize a scrub and that a prefix of retired-port packets leaves the new stream's delivered data unchanged. GNATprove checks the status-zero precondition at the scrub call and the zero-poll postcondition. The test uses a trusted, sole supervisor and a fixed pool. It provides no general DMA revocation mechanism for arbitrary drivers.

### Live driver replacement

**A driver fault does not advance the supervisor's batch number or replenish its CPU reservation.** The coordinator advances the number for each new exchange. A retry retains the same number. Only one exchange may be outstanding.

* [Machine.Reissue](kernel/initial/machine.adb) runs under the trap lock. The existing owner and service checks precede operation 23. The SPARK postcondition for success requires a finished, periodic, non-constructing child, the same credit, renewal window, image and entry argument, a fresh identity, and cleared runners and links. The routine uses the existing fresh-memory and mapping paths. An ordinary budget cutoff still resumes saved registers.
* [Services.Replace and Serial.Transfer](display/initial/services.adb) keep the supervisor's input cursor, pending output and batch identifier through replacement. The owner remaps the exchange page. The replacement [opens a fresh port](mac/board/network_start.adb) and resets the device before accessing the rings. A packet has two 64-bit header words and up to 474 data words. A pull gets 1–32 input bytes. The driver checks the echoed batch number and reply size before it yields.
* The [Mac session](mac/session.inc) serializes connections and retains the last complete request and reply in memory. An identical retry receives the same bytes. A gap or different payload with the same number stops the helper. [Lean](mac/model/Vsock.lean) proves duplicate replay with the original answer and rejection of a changed request for the abstract cache. [Session.tla](mac/model/Session.tla) checked 39 states over three exchanges and at most two faults within one budget window. Refunding credit, forgetting the cached response, skipping a batch and accepting a stale kill all broke the corresponding invariants.
* [AppKit](mac/main.m) exercises a saved Fennel global and a stale kill. [The disposable desktop test](mac/reopen.sh) injects a stale reply after the Mac has consumed input. It then kills two successive executions after output delivery but before yield. The same prompt checks boot ID, VM process, drawing generations, a 65,536-byte Space round trip and the edited UTC clock. A second VM rejects a saved handle with an earlier boot ID even when the numeric ID matches.

Recovery assumes a live coordinator, worker and host cache, correct assembly primitives and a device that honors reset. The proofs do not verify Objective-C, end-to-end progress or arbitrary driver behavior. One fault per exchange can be retried. A failed replacement or port exhaustion stops recovery. Port numbers 49152–65535 are never recycled within a boot. A silent hang that produces no fault requires separate detection. The console session does not survive a host process or VM restart.

## Desktop programs and namespaces

**A committed journal revision can be replaced only once. A published program retains its original bytes.** The [guest actor](display/collection.c) stages fragments in private memory, commits complete objects before the [compiler client](spaces/compiler.lua) publishes their names, and inserts a fork and its origin in one transaction. The [journal client](spaces/collection.lua) waits for acknowledgement before applying an append. Compaction advances the storage revision even when the Space cursor stays fixed.

* [Collection.tla](display/model/Collection.tla) checked 27 states for one journal and object across staging, publication, replacement and crashes. Early publication, object overwrite and accepting a stale revision each broke an invariant. [Lean](display/model/Collection.lean) proves the original expected revision fails after a successful write. The [SPARK guard](display/initial/collection_guard.ads) checks the revision, immutable creation and signed SQLite counter limit. The [initial project](kernel/initial/prove.sh) discharged 784 checks. Storage, network and disk proved 27, 106 and 129 checks respectively.
* **A startup grant requires owner authority and an accepted image. Each drawing slot can receive at most one startup hold per boot.** [Autostart.tla](display/model/Autostart.tla) explored 38 states. Ignoring the owner, paying a failed launch, paying twice or rewiring a selection each broke an invariant. [Lean](display/model/Collection.lean) checks the abstract bound. GNATprove checks the [issuer's limit contract](display/initial/desk_book.ads). The [display project](display/prove.sh) discharged 547 checks.
* **A consumed trial cannot select the fork again without a new request. A rejected trial installs no drawing and spends no drawing grant.** [Trial.tla](display/model/Trial.tla) explored 11 states with crashes before and after selection. Keeping the ticket and bypassing validation each produced a counterexample. [Lean](display/model/Collection.lean) proves rejection and no retry after a claim. GNATprove checks the [SPARK decision](display/initial/space_loader.ads) and staging bounds. The model assumes an atomic claim, stable journals during preflight and a working parent. It excludes runtime health and storage failures.
* The [trial test](display/check-trial.fnl) ran a clock-only fork, killed the disposable guest and recovered the parent under four-CPU HVF and 36-CPU TCG. Missing actors, changed revisions and device swaps fell back in the same boot. The HVF test also checked owner access and a selective merge. The [guest SQLite ticket](display/trial.inc) and trusted console remain outside those proofs.
* [Boot tests](display/check-boot.fnl) on four HVF and 36 TCG CPUs ran the installed desktop without the shell, compiler or loose programs. They exercised plan compaction, missing and stale selections, owner revocation and manual refueling after exhaustion. A separate [10-CPU Drawterm run](build/verification/boot-saved.log) booted a private copy of an existing collection twice. The saved amber UTC clock appeared alongside the original clock and simulation. The ledger recorded the same ELF fingerprint on the second boot.
* [Launch.tla](display/model/Launch.tla) checked 68 states. A launch uses one snapshot and only an accepted fresh launch replaces the pinned image and input. Mixing revisions, ignoring a stale build and replacing the pin on rejection each gave a counterexample. [Lean](display/model/Collection.lean) shows that rejection followed by replay preserves the old selection in the abstract transition. GNATprove checks the corresponding [postcondition](display/initial/space_loader.ads), buffer bounds and the existing ELF decoder's entry constraints.
* The [grant tests](display/check-grants.fnl) compared guest receipts with the host's shasum -a 256 for ELF files ending on both sides of the hash padding boundary, an exact 3,968-byte fragment boundary and the 65,536-byte maximum. The [launch test](display/load.fnl) also checks the architecture override and a new surface on pinned replay. A [10-CPU HVF run](build/verification/collection-saved.log) started and restarted the saved UTC clock with host collection requests blocked and verified its amber pixels and ledger fingerprint.
* [Guest crash test](display/check-collection.fnl) passed with 4 HVF CPUs and 36 TCG CPUs. After an interrupted upload, the completed fork merged, the updated binding survived and the partial object remained invisible. Replaying a stale checkpoint and rewriting an immutable object failed. Storage traffic left the bookkeeper's ticks unchanged. A missing provisioned disk stopped the launch.
* [Drawterm reboot test](display/check-reopen.fnl) restored just two disks, with the compiler disabled and host collection requests blocked during launch. It checked source, namespace, origin, image fingerprint, revoked binding and amber pixels. The [LAN test](build/verification/collection-lan.log) exercised the shared Space preview on a 10-CPU guest attached to a 36-CPU Station.
* The models assume atomic commits, a cooperating publisher and correct decoding. The proofs exclude the [C journal reader](display/resolve.inc), SQLite, storage devices, imported operations, SHA-256 functional correctness and the host. The trusted Mac installs the initial collection and supplies the bootstrap, boot ID, profile and compiler output. Manual launches still use its channel selection and renderer occupancy. The model does not prove the installer, ledger transactions or complete boot sequence. The [guest loader](display/initial/space_loader.adb) gets the selected program bytes from the collection actor for boot, start and replay. [Scope and storage limits](display/README.md#where-does-my-program-live).

## Desktop sponsor recovery

**One committed authorization can fund only its intended actor and tick count, once.** The [desktop issuer](display/initial/desk_book.adb) holds one pending approval. The very next command must issue the approved grant. The issuer consumes the approval before calling Keel and tracks the attempt until exhaustion or retirement. Crashes leave assigned holds for forfeiture on the next boot. Unassigned tickets remain redeemable.

* [Book.tla](net/model/Book.tla) models one designated recipient. Redirecting the grant to a second slot violates `Matched`. [Book.lean](net/model/Book.lean) proves that successful issue matches both fields and clears the modeled permission. The [shared SPARK guard](net/keeper_policy.ads) checks the recipient and ticks and bounds one recovery grant to a quarter of the counter frequency. The issuer tracks whether it already used that grant.
* GNATprove discharged 906 checks in the initial project, 27 in storage policy, 106 in network policy and 129 in disk. The privileged link contains three SPARK units and two assembly units. The [receipt adapter](storage/desk_receipts.adb) passes SPARK legality checks. These results assume the imported operations. They do not prove the complete protocol, C code, SQLite, block flushing, host authority or progress under overload.
* [Crash test](display/check-book.fnl) on HVF and TCG reached recovery with no client credit, reclaimed a deposit receipt, exhausted the compositor and killed the disposable guest with an assigned 200 ms grant and an unassigned 2 ms ticket. Two reboots showed one forfeiture, no second issue, a refundable ticket and conserved totals. [Drawterm](display/check-reopen.fnl) checked the Funding controls, paused display and saved clock across boots. The [LAN run](build/verification/desktop-lan.log) connected a 10-CPU Drawterm guest to a 36-CPU resident Station. Three surfaces advanced on the same boot that exchanged four UDP replies and previewed a local fork. Run [the desktop checks](display/README.md#build-and-check) on disposable data.

## Station sponsor recovery

**Every issued grant requires a committed hold. Only a retirement receipt releases unused credit.** The [EL0 issuer](net/initial/network.adb) selects exhausted actors from settled kernel samples. It waits for the [private bookkeeper](net/station-book.c) to commit all selected rows before issuing any grant. It cannot charge a packet to the bookkeeper. The bookkeeper gets one scheduler slot outside the four packet slots, a private SQLite volume and a separate CPU allowance. [Funding and units](sql/README.md#the-resident-station).

* [Book.tla](net/model/Book.tla) checked [141 states](build/net/model/Book.log) for one actor, three grants, a bounded budget for bookkeeping and crashes on either side of issue. Early issue, redirecting a grant, discarding an unresolved hold and billing packet execution to the bookkeeper each broke an invariant. The model counts cumulative reservations and returns. It abstracts SQLite commits as atomic and does not establish progress.
* [Book.lean](net/model/Book.lean) proves the recovery equation covers the previous hold and the new grant, and that adequate returned credit needs no new funding. [SPARK](net/station_grants.ads) checks the bounded row transition, including rejection without mutation, one increment per grant and full charging on renewal. The [GNATprove run](build/verification/guest-volume-proof.log) discharged 608 kernel, 129 disk and 101 network checks. It covers mapping contracts and row policy, leaving the issuer protocol, SQLite, C adapter, assembly, virtual hardware and host outside the end-to-end proof.
* [The disposable test](net/check-book.fnl) passed on [HVF and TCG](build/verification/book-test.log). All four actors ran out of time. An interface-only refill let a packet reach the guest while its application was stopped. A service-only refill produced one reply. Another refill changed neither holds nor bookkeeper ticks. Killing QEMU before retirement forfeited outstanding holds once. A clean reboot reused the remaining credit. The test kills only its own temporary VM.
* [The 36-CPU LAN test](build/verification/book-lan.log) delivered 36 replies across concurrent and reattached desktops. After orderly retirement and reboot on `stud1.local`, all four attempt numbers advanced from 1 to 2, all four spent totals survived and no credit was forfeited. The shared Space retained its identity at revision 40.

## Offline Station forks

[Shared.tla](net/model/Shared.tla) explores two clients taking and publishing snapshots of one key through four revisions. Removing either the live version check or the absent key's deletion marker produces a stale commit. [Shared.lean](net/model/Shared.lean) proves that a current revision newer than a valid fork cut fails the acceptance guard, for either initial presence or absence. The argument assumes serialized commits and monotone revisions within a stable Space ID. GNATprove proves that [the guest's SPARK decision](net/space_guard.ads) requires a live revision match or a sufficiently old marker for an absent key. The guest calls this guard inside a SQLite transaction. The [device model](kernel/model/Device.tla) and [Lean pinning theorem](kernel/model/Device.lean) apply separately to each boot grant. The NIC alone has an interrupt line. The new [SPARK mapping contracts](kernel/initial/regions.ads) check empty destinations, unchanged unrelated entries, and read-only code versus non-executable data. The [guest installer](net/initial/network.adb) also tries a second grant to a different child and requires denial.

The [integration test](net/check-shared.fnl) used two four-CPU desktop guests and the 36-CPU resident Station on `stud1.local`. The [guest database](net/space-service.c) imported the former Space at revision 24. Both desktops disconnected after the Station committed a write whose UDP reply was dropped. A new guest boot reopened the same ID at revision 29, with 18 VFS reads, zero writes and zero flushes at startup. The new clients recovered both live values and deletion markers. Retrying the lost write returned `already`. Of two concurrent changes at one head, one committed and the other saw `retry`, then `changed`. Cleanup left revision 40. See the [LAN run](build/verification/volume-lan.log) and [local migration test](build/verification/legacy-station.log).

The Station test covers a reboot after commit. The [separate SQL crash test](sql/reboot.fnl) covers an interrupted transaction using the same VFS. The [proof results](build/verification/guest-volume-proof.log) assume the trusted boot ELF, assembly and device contracts. They do not verify the C implementation, SQLite, device behavior, host or end-to-end durability.

The [graphical test](display/tour.fnl) also previewed a fork on the 10-CPU live desktop with the Cocoa build. A fresh GitHub checkout of [Drawterm `d874889`](https://github.com/Leimy/drawterm/commit/d874889eb3b438c2f31e91915cf5e4d0a1763c1f) passed the [live desktop check](display/README.md#build-the-cocoa-drawterm-fork) on four CPUs, including graphical readback and hot-loading a UTC clock.

## Single initial actor and live desktop

[The build check](kernel/initial/check-link.sh) allowlists the privileged link inputs, then checks the compilation language and source for each unit. [Two negative links](kernel/initial/check-rejection.sh) exercise an extra C input and a renamed C input. [The desktop test](display/check-initial.fnl) compares the boot image prefix with the standalone kernel and runs the real display protocol on four and 36 TCG CPUs. It holds the clock input constant and checks that the clock credit stays fixed as the simulation moves between CPUs. It checks for actual steals over 40–160 updates without prescribing the order of the winners. It also checks completed scheduler turns, frame masks, trap traces, tickless idle, wakeup and balanced drawing and network receipts.

[The parallel test](native/initial/parallel.adb) observed overlapping turns on four and ten CPUs under HVF and on four and 36 under TCG. The 36-CPU run exercised CPUs 1, 2 and 35. Tests also cover duplicate claims, stale identities, preemption, fault isolation, delegation and refund. See [the commands](kernel/initial/README.md#boundaries-and-evidence). GNATprove discharged **906 checks** in the [SPARK project](kernel/initial/initial.gpr) across the kernel, standalone actor examples, desktop bootstrap, service code, queue transitions, ELF decoder, network bootstrap and SPARK network units. The DMA and datagram units overlap with the network proof project. These include bounds, initialization, grant arithmetic and page permissions. The proof assumes the assembly interfaces and serialized kernel transitions. Startup, interrupt delivery, cache and translation maintenance, multicore interleavings and the Mac are outside its scope.

The [Drawterm check](display/tour.fnl) measures the longest gap between new simulation pictures as well as the average frame rate. With the previous one-second initial grant window, a four-CPU guest repeatedly paused for 394–501 ms while the clock was visible. Killing the clock left the stalls intact. With the separate serial actor at 4 ms every 16 ms and a scheduler per CPU, two-second HVF samples gave the following results. Timing varies with host load.

| Guest CPUs | Clock | Simulation frames/s | Longest gap | Simulation CPUs observed |
|---|---|---:|---:|---|
| 4 | Visible | 53.7 | 27.2 ms | 1–3 |
| 4 | Hidden | 53.6 | 20.2 ms | 1–3 |
| 10 | Visible | 54.0 | 32.4 ms | 1–9 |
| 10 | Hidden | 54.2 | 21.5 ms | 1–9 |

The test also ran the local clock, simulation and UTC clock together under HVF, edited and reloaded the UTC program and checked pixels through Drawterm. [The captured desktop](build/display/three-surfaces.png) shows all three channels. The four-CPU [reopen check](display/check-reopen.fnl) exercised three boots on a temporary collection and recovered the edited clock with compilation disabled.

### One desktop and network boot

**A drawing request and a UDP request can use the same local slot without sharing a grant, a pending reply or a queue entry.** One coordinator serializes requests and drains each published batch before collecting it. Workers in a batch can run on different CPUs.

| Evidence | Scope |
|---|---|
| [Station.tla](kernel/model/Station.tla) | TLC explored 21 states with one slot per group, independent funding and a shared serial request. It checked accounting, reply tags and progress with a funded peer under fair steps. Aliasing the slots, crossing replies, borrowing credit and waiting for both grants each produced the expected counterexample. |
| [Station.lean](kernel/model/Station.lean) | Drawing and networking occupy disjoint channel ranges for all four local indices. Any finite sequence of charges to the other group preserves the projected balance. The theorem assumes correct attribution of turns. |
| [SPARK](display/initial/work_queues.ads) | GNATprove checks the upper channel selection, the drawing mask and preservation of the live mask through claims and releases. [Regions](kernel/initial/regions.ads) bounds the 18 shared pages below the privileged stacks. |
| [Desktop IRQ test](display/check-initial.fnl) | With server ELFs in the network slots, a frame alone woke a quiet desktop on 4 and 36 TCG CPUs. The network grants decreased while all drawing balances stayed fixed. The test also checks the serial cutoff, tickless idle and retirement receipts. |
| [Fennel](display/network.fnl) and [SQLite](display/check-grants.fnl) | On 4 and 36 emulated CPUs and 10 HVF CPUs the guest originated UDP while the compositor was unfunded. With the NIC exhausted, a local `:station` directory read still completed. The test checked binary payloads, stale and duplicate grants, seven actor names under one ledger boot and zero outstanding holds. |
| [Drawterm](display/tour.fnl) | [Ten-CPU HVF capture](build/display/udp-desktop.png) with two clocks and the simulation. The Fennel console received an uppercase reply and checked that both views reported one boot and PID. |

Build with `./display/live-build.sh` and `./spaces/repl.sh --build`. Run `./fnl display/check-grants.fnl tcg` for the console and ledger checks or `./display/terminal.sh --check-live --cpus 10` for the window. The models abstract the serial transport and the host. The tests exercise the real adapters with one private Ethernet peer. They do not establish delivery over an arbitrary network.

### Device ownership and interrupts

[The Apple networking test](mac/station-check.sh) exercised a real VirtIO NIC in the desktop VM with 4 and 10 local CPUs against one resident 36-CPU Station. It checked that an unfunded send emitted no frame, then exercised uppercase, empty echo and a 1,472-byte binary echo across a vsock restart. A separate run used a copy of the previous app's first-install volume. The C network driver, remote service, host carrier and DMA behavior are outside the SPARK proof. Interrupts latch while the console waits. The Apple coordinator services them on its next turn, including display ticks and reply collection.

**One device stays bound to one execution for the boot.** Retiring the driver cannot give a replacement the ability to rearm the interrupt. A notification carries no credit.

| Evidence | Scope |
|---|---|
| [Device.tla](kernel/model/Device.tla) | TLC explored 24 states with and without a boot grant for a device, a single event and two executions sharing a slot in succession. With fair notification, refueling and execution, a latched event reaches the handler or the owner retires. Six broken variants respectively ignore the grant, retain setup access, reassign the device, check only the slot, lose an interrupt or create credit. Each violates its intended invariant. |
| [Device.lean](kernel/model/Device.lean) | `pinned` and `noInheritance` cover arbitrary lists of operations on a nonzero binding. They assume serialized transitions and a replacement with a fresh identity. `applePool` checks the Apple buffer layout arithmetic assuming the C driver uses its specified offsets and lengths. |
| [Machine](kernel/initial/machine.adb), [Grants](kernel/initial/grants.ads) and [Regions](kernel/initial/regions.ads) | GNATprove checks the binding transition, removal of setup leaves and installation of the twelve mappings into empty leaves. User-mode startup checks that the issuer cannot rearm and the other actors cannot acquire the device. |
| [Guest test](net/initial/check.fnl) | The desktop and headless profiles share one image with the standalone kernel's privileged bytes. Tests passed on 4 and 36 TCG CPUs and 10 HVF CPUs. They rejected a device without translated DMA support, obtained a reply before the next serial command and checked each grant through exhaustion, renewal and ledger reopen. TCG traces stayed quiet during the idle samples. |
| [Paired guests](net/PAIR.md) | Two local VMs exchanged UDP under HVF and TCG. An application exhausted 1 ms, then completed the pending packet after refuel without retransmission. Dropping another packet left the sender waiting. |

Run `./net/initial/build.sh`, then `./fnl net/initial/check.fnl tcg --cpus 4`. The evidence assumes a trusted [first program](net/initial/network_start.adb) and cooperating schedulers. Neither the models nor the SPARK contracts prove the PCI, SMMU or interrupt hardware, assembly ordering, C actor code, host ledger or end-to-end packet delivery.

### Desktop work stealing

**Only one scheduler may claim a queued channel. A late release must preserve a newer wakeup.** CPU 0 can be absent from the interval between publication and completion.

| Evidence | Scope |
|---|---|
| [TLA+](kernel/model/Queue.tla) | TLC explored 223 states with two peers, a sender and a sleeping receiver while the producer and home scheduler take no steps. Four broken variants admit a second claimant, erase a recheck, charge for a miss or require the home scheduler to continue. Completion assumes weak fairness of the remaining steps and finite work. |
| [Lean](kernel/model/Queue.lean) | `exclusive` excludes a second winner even when a held channel has another wakeup. `noLostWake` preserves a pending request across any finite sequence with no successful new take. Both are axiom-free. |
| [SPARK queue](display/initial/work_queues.ads) and [grants](kernel/initial/grants.ads) | GNATprove checks the bit transitions, including preservation of competing claims and rechecks, plus owner checks and replacement or extension of runner identities. [Machine.Run](kernel/initial/machine.adb) checks the current identity and slot and enforces one running frame. |
| [Guest race](display/initial/outage.adb) | A test boot gives the CPU 0 scheduler 20 ms per 250 ms. CPU 1 yields a worker and checks that revocation prevents a further run. It then parks. After CPU 0 exhausts its allowance, two peers enter the production scheduler with the same observed queue. One comparison must fail. The worker resumes, yields six times and finishes with 42 before renewal. Only the first collection succeeds. The host checked the timestamps, turns, misses and refund on 4, 10 and 36 TCG CPUs and 4 and 10 HVF CPUs. |

After `./display/live-build.sh`, run `./fnl display/check-initial.fnl` for the 4- and 36-CPU suite or `./fnl display/check-initial.fnl --outage tcg --cpus 10` for the race alone. The [live protocol test](display/check-initial.fnl) uses the normal desktop. The race uses a separate EL0 fixture to stage contention. The models assume atomic publication, correct assembly and cooperative peers. They do not prove hardware ordering, fairness of a particular scheduler, recovery after failure while holding a claim or indefinite progress of a desktop without new input.

### Independent service budgets

**An empty periodic grant cannot run before its deadline. Retrying cannot charge a peer.** A completion arriving between a mailbox check and a wait must remain observable, including across a cutoff.

| Evidence | Scope |
|---|---|
| [TLA+](kernel/model/Service.tla) | TLC explored 28 states with a three-step output, two credit windows and an independent worker. Four broken variants accept an early retry, charge a peer, replay a byte or drop a signal. Completion assumes weak fairness of dispatch, execution, renewal, the worker and the wait step. |
| [Lean](kernel/model/Service.lean) | `stopped` proves that any finite interleaving of early retries and worker charges leaves the saved cursor and zero balance intact. The peer pays exactly for its own steps. `oneWindow` gives a late run one allowance. Neither result depends on axioms. |
| [Grants.Account](kernel/initial/grants.ads) and [Machine](kernel/initial/machine.adb) | GNATprove checks the pre-deadline debit and the new window's capped credit. A successful local `Run` needs an authorized, ready target with prior credit or a reached deadline. Other credits and CPU targets stay unchanged. `Signal` latches notifications outside a committed wait. |
| [Live boot and overlap test](display/check-initial.fnl) | A temporary 1 ms per 20 ms grant forces serial cutoffs. The CPU 0 scheduler counts returns from the driver and completed exchanges. A single exchange can span several windows. The [test coordinator](display/initial/exercise.adb) uses 1 ms every 100 ms, retries early and collects a worker on a secondary CPU before the first deadline. The host checks every byte after resumption. |

The overlap test substitutes the CPU 0 policy in user mode. The normal desktop waits for the serial reply and still depends on host input for new frames. The models abstract timer precision, saved instructions, UART behavior and counter wrap. Agreement with implementation is checked by review and guest tests.

### Warm kernel handoff

The [desktop kernel lab](mac/WARM.md) may replace only the inactive bank after the old device owners have drained and every secondary CPU has parked. The last accepted bytes remain available until a successful user-mode probe. A failed recovery attempt halts.

- [TLC](kernel/model/Handoff.tla) explored 71 distinct states with two banks, two secondary CPUs and three boot transitions. Stale selection, missing reset, missing park, early promotion, repeated recovery and overwriting the good bank each produced a counterexample.
- [Lean](kernel/model/Handoff.lean) proves five properties without axiom dependencies. Staging preserves the good bank and installs the candidate in the other. Failure selects the saved image once, recovery failure halts, and a later live boot advances the epoch.
- [GNATprove](mac/prove.sh) checks the [decision function](mac/board/warm_policy.ads), fixed [ELF segment bounds](display/initial/space_loader.adb), scheduler and [shutdown code](display/initial/desktop.adb). [Disk proofs](disk/prove.sh) include the block reset routine. The [build](mac/warm-build.sh) checks privileged link inputs, compares recovery pages, and rejects a decision function with imports or stack use.
- [Desktop tests](mac/warm-session.fnl) ran on four and ten vCPUs. Each session built the candidate after the first frame, accepted it, recovered from a timeout and a fault, and switched twice more. AppKit displayed fresh clock and simulation frames after a switch. The [original staged test](mac/warm.fnl) exercises a smaller board with only vsock.

The models assume reliable parking and device reset. The assembly, compiler, trusted local builds, host validation, EL0 orchestration, SQLite, device behavior and integrity of the recovery page remain in the trust boundary. The models and source checks do not establish end-to-end recovery or progress. The watchdog covers the first probe. A later desktop failure can still require restarting the VM.

```sh
./kernel/model/check.sh
build/caps/tools/lean/bin/lean kernel/model/Handoff.lean
./mac/prove.sh
./disk/prove.sh
./mac/kernel-lab.sh --check 4
./mac/kernel-lab.sh --check 10
./mac/kernel-lab.sh --smoke
./mac/warm-build.sh
./fnl mac/warm.fnl 4
```

### Compacting merged pages

**Invariant.** Changing a revision's representation preserves every word, its identity and all earlier leases. The issuer chooses a spare frame, excludes any other private reservation, finishes writing every selected word and only then changes the directory. A capacity shortage must still permit an ordinary read when a lease slot is available.

| Evidence | What was checked |
|---|---|
| [TLA+](kernel/model/Compact.tla) | TLC explored 33 states with two words, one held lease, a two-mount threshold and a potentially busy target. Buying early, selecting the wrong source, overwriting a busy frame, forgetting the old lease and publishing an incomplete page all produced the expected counterexamples. |
| [Lean](kernel/model/Tree.lean) | Four additional theorems establish selected-word equivalence, preservation of a prior lease on a spare-frame write, distinct private reservations and equivalence across arbitrary finite sequences of representation changes. Lean reported no axiom dependencies. |
| [SPARK](mac/board/page_trees.adb) | GNATprove checks the bounds of the threshold and destination addresses, the spare-frame and distinct-reservation conditions at the copy call, and preservation of revision identity, ancestry and other directory slots in `Redirect`. |
| [Guest](mac/board/deep_trial.adb) | Scans after 4,096 generations, a fold of 512 leaf edits and a four-way merge. A suspended reader checks its original view before and after compaction and closing the public handle. The test fills the pool, defers copying, retries and verifies final reclamation. |

The [issuer and hardware assumptions](#revision-trees) still apply. The models treat the selector and physical read/write primitives as faithful. The proofs do not establish optimal pricing, a bound on latency or unbounded simultaneous storage. The operating limit is the number of live frames and handles, independent of historical depth until generation exhaustion.

Run `./kernel/model/check.sh`, `build/caps/tools/lean/bin/lean kernel/model/Tree.lean`, `./mac/prove.sh` and the [depth and actor benchmark](mac/IPC.md#deep-merges-and-automatic-compaction).

### Merging revision trees

**Invariant.** Publication leaves all existing views intact. Every result word comes from a retained input frame and reflects both edits whenever they agree or only one side changed it. Two distinct edits of the same word reject the entire merge. Neither the directory nor the data pool may lose a live input on rejection.

| Evidence | What was checked |
|---|---|
| [TLA+](kernel/model/Merge.tla) | TLC explored 1,768 states over two keys, two words, three values per word and a common zero base. It checked originals, first conflict, agreement and reuse after closing either sibling. In-place mutation, choosing a winner on conflict, flipping the wrong bit and forgetting the alternate frame each failed the expected invariant. |
| [Lean](kernel/model/Tree.lean) | Seven merge theorems with no axiom dependencies. They cover conflict detection, successful agreement, frame selection, distinct keys, mixed reads, immutability through arbitrary finite publications and writes to spare frames, and pinning each selected frame. The model indexes a view by word while keeping allocation at frame granularity. |
| [SPARK](mac/board/page_trees.adb) | GNATprove checks the three-way choice in `Choose`, the directory substitution in `Combine`, and publication into a vacant slot while preserving all other slots in `Install`. `Spare` excludes alternate frames too. `Publish` clears superseded selectors. |
| [Guest](mac/board/tree_trial.adb) | Independent scans of the base, both inputs, failed and successful merge cases and later forks. The tests exercise offsets 63, 64 and 511, equal writes, a stale or incorrect base, both input orders, a live reader on another CPU and a same-page merge with zero spare data frames. |

The [revision tree assumptions](#revision-trees) apply. The synchronous issuer retains all input handles until collecting the finite resolver. The trusted resolver can write only its own private state and a mailbox among these mappings. Models assume that manifest encoding, mapping grants and bitmap storage implement the abstract choices. Imported loads and stores, hardware retirement, resolver progress and application-level record invariants remain outside these proofs. A reader of a mixed page can see both whole source pages.

Run the checks below for revision trees. The [same benchmark](mac/IPC.md#merge-two-forks-without-copying-payload-pages) reports merge and read costs.

### Revision trees

**Invariant.** Every visible page of a live revision, reader or editor retains its published bytes. A page is eligible for reuse exactly when no directory entry refers to it as inherited data or writable scratch. A reused slot rejects a previous generation's handle.

| Evidence | What was checked |
|---|---|
| [TLA+](kernel/model/Tree.tla) | TLC explored 10,292 states with three slots, two keys, two extra frames and four generations. Ignoring a reader changed a saved view. Publishing before retiring the writer left a writable alias. Accepting a delayed drop released a different generation. The [runner](kernel/model/check.sh) requires each counterexample. |
| [Lean](kernel/model/Tree.lean) | Five theorems with no axiom dependencies. Writes to spare frames preserve a held view over arbitrary finite histories. Inherited pages remain pinned, replacing a unique key removes its old frame from that view, releasing the last reference makes a frame spare and a stale drop leaves all slots unchanged. |
| [SPARK](mac/board/page_trees.adb) | GNATprove checks that a selected spare is absent from every slot, publication replaces only the selected key and clears scratch, and release preserves other slots and leaves the directory unchanged on rejection. |
| [Guest](mac/board/tree_trial.adb) | Full-word scans of ancestors, siblings and descendants, a fault on an inherited page, failed and uncommitted edits, a reader on another CPU, zeroed reuse, delayed handles and an eight-page chain. With all frames held, the ninth edit fails while the leaf remains readable. |

The [base block assumptions](#immutable-buffer-revisions) apply. The issuer is trusted to serialize allocation, keep handles private, mount only fresh finite actors and collect them before reusing mappings. It retains write authority over the extra pages. The models assume effective retirement and faithful mapping of the directory. They do not prove the processor, imported stores, issuer protocol as a whole or eventual collection. The base block remains pinned.

Run `./kernel/model/check.sh`, `build/caps/tools/lean/bin/lean kernel/model/Tree.lean`, `./mac/prove.sh` and the [guest benchmark](mac/IPC.md#seal-a-fork-and-reclaim-pages).

### Immutable buffer revisions

**Invariant.** Once sealing succeeds, the original 512 pages stay equal to the snapshot at publication. No writable mapping or pending writer effect survives. A newly granted execution sees the same physical block read-only. Edits affect only private fork state.

| Evidence | What was checked |
|---|---|
| [TLA+](kernel/model/Seal.tla) | TLC explored 154 states over two CPUs, two keys and a branch. Local-only invalidation, an incomplete drain, a writable reader, editing the parent and reopening the writer each violated `Immutable`. |
| [Lean](kernel/model/Seal.lean) | `immutable` rules out a store in any finite published history, given a sole pre-seal writer and completed withdrawal. `onePage` and `privateEdits` establish page selection, unchanged other entries and reuse of the private value. Lean reported no axiom dependencies. |
| [Keel](kernel/initial/machine.adb) | `Transfer` with identical source and destination replaces the writable descriptor with `Block_RO` under the trap lock. The order check in [ipc-build.sh](mac/ipc-build.sh) covers both invalidation calls. `Grant_Read` changes only the target mapping. After sealing, `Exchange` preserves the revision and frozen flag and permits only unchanged block entries or read-only mappings. |
| [EL0](mac/board/page_spaces.ads) | GNATprove checks the data dependencies of `Put` with the block as input only, array bounds, dirty page accounting and monotone draft revisions. The [guest test](mac/board/revision_trial.adb) compares every word of the fork and parent with independent expected values. |

The [handoff assumptions](#exclusive-buffer-handoff) apply. This is a boot-pinned, CPU-only block with a trusted initial issuer. The model assumes an effective ASID broadcast and completion of prior stores. It does not establish hardware correctness, absence of DMA aliases, an end-to-end refinement of Ada to Lean or durable storage. The test checks a fault outcome after an access marker and checks the surviving data. It does not decode an exception syndrome.

Run `./kernel/model/check.sh`, `build/caps/tools/lean/bin/lean kernel/model/Seal.lean`, `./mac/prove.sh` and the [revision benchmark](mac/IPC.md#seal-share-and-fork-a-buffer) from a built checkout.

### Exclusive buffer handoff

**Invariant.** After a successful move and until a later grant back, the previous execution has no writable translation for the block on any CPU. No prior store may become visible after handoff. Only the current owner may move the current revision. A transfer request from an earlier revision stays stale even when the owner regains the mapping.

| Evidence | Scope |
|---|---|
| [TLA+](kernel/model/Buffer.tla) | TLC explored 123 states with two CPUs, two owners and up to three handoffs. Local-only eviction, leaving old writes outstanding and publishing early violated exclusivity. Accepting an old revision after a round trip violated freshness. |
| [Lean](kernel/model/Buffer.lean) | `exclusive`, `noZombie` and `returned` check arbitrary finite histories and CPU types. The abstract move removes the departing actor's cached or pending effects. The theorems have no axiom dependencies. |
| [SPARK](kernel/initial/machine.adb) | `Exchange` checks the boot grant, pinned execution IDs, exact revision, writable source and absent destination. `Transfer` requires distinct slots and a nonwrapping revision. Its postcondition clears the source entry, installs the destination, preserves other actors' maps and advances the revision. [Regions](kernel/initial/regions.ads) excludes the block slot from default and extension descriptors. |
| [VZ trial](mac/board/buffer_trial.adb) | On four and ten CPUs, the sender warmed both ends of the block on the last CPU and moved it on CPU 0 in 32 successive rounds. The receiver returned it 31 times. The trial rejected stale and non-owner moves. After the final move the same sender resumed on the last CPU, attempted a store and was collected with fault status. The receiver verified its own bytes survived. |

The proof relies on the [translation assumptions below](#translation-retirement), serialized traps, one CPU at a time per execution, a reserved physical block with no other writable aliases or DMA, and the architectural completion of the broadcast and store barriers. The [trial build](mac/ipc-build.sh) checks the order of both descriptor stores and invalidation calls in the linked VZ image. The transfer routine calls the existing `Invalidate` before granting and again after installing the leaf. The compiler and assembly are trusted. The guest checks a fault outcome and preserved data, without reporting a syndrome or guaranteeing a physical TLB hit. No machine-checked refinement connects the model to Apple hardware. There is no promise of erasing copies already made, detecting old pointers after a legitimate regrant, or retaining immutable historical bytes. The ordinary shared mailbox and ring retain their writer mappings.

Run `./kernel/model/check.sh`, `build/caps/tools/lean/bin/lean kernel/model/Buffer.lean`, `./mac/prove.sh` and the [guest experiments](mac/IPC.md#who-can-write-after-publication) after the Apple build.

### Translation retirement

**Invariant.** For each ASID on every CPU, a usable cached translation must belong to the currently authorized mapping, including the physical page and access rights. A retired tag has no usable entries until its next binding. A departing CPU must stop walking the old root before another CPU can reclaim it.

| Evidence | Scope |
|---|---|
| [TLA+](kernel/model/Translation.tla) | One tag, one virtual address, two CPUs and two distinguishable mappings. TLC explores 26 states. Local-only invalidation, unlocking before detachment and skipping init's invalidation each violate an invariant. |
| [Lean](kernel/model/Translation.lean) | `fresh`, `noZombie` and `rebind` model arbitrary finite sequences with arbitrary CPUs, tags and entries. Binding requires an empty tag. Revocation evicts that tag across CPUs. Lean reports no axiom dependencies for the latter two theorems. |
| [SPARK](kernel/initial/machine.adb) | `Effective` separates automatic and installed tags. `Choose` checks the encoded tag. `Retire` requires a stopped non-init slot and clears the L1 link. Collection checks every released descendant. [Descriptor contracts](kernel/initial/regions.ads) constrain non-global user leaves, staging, board and extra mappings. |
| [Guest tests](mac/board/ipc_trial.adb) | On four and ten CPUs the last CPU warms a writable mapping. CPU 0 drops it, occupies the old slot, then installs the same ASID on a different root. Across 32 rounds per guest the replacement writes the new page or stops on a read-only or absent mapping. The old page stays unchanged. Duplicate live tags are rejected. Template collection and periodic reissue also drop the old grants. |

The [link check](kernel/initial/check-link.sh) inspects the broadcast instruction and barriers and checks that the root switch precedes unlock. This guards two assembly sequences. The proofs assume serialized transitions, unique live tags, complete coverage of mapping changes, stable global supervisor mappings and a single inner-shareable domain. In particular, Lean assumes valid fills and completed revocation. GNATprove treats [the assembly](kernel/initial/entry.S) as a machine primitive. There is no machine-checked refinement from AArch64 to Lean. The architectural dependency is [Arm's ASIDE1IS operation](https://support.arm.com/documentation/ddi0601/2026-03/AArch64-Instructions/TLBI-ASIDE1IS--TLBI-ASIDE1ISNXS--TLB-Invalidate-by-ASID--EL1--Inner-Shareable). CPU translation invalidation does not stop device DMA.

After the Apple build, run the following checks with the local proof tools installed. The [IPC runner](mac/IPC.md) runs the guest tests before timing.

```sh
./kernel/model/check.sh
build/caps/tools/lean/bin/lean kernel/model/Translation.lean
./mac/prove.sh
./mac/ipc-build.sh
./fnl mac/ipc.fnl 9
```

### Exclusive dispatch

A worker CPU owns a turn from the moment Keel publishes its assignment until the stopped actor's frame has been saved and the assignment cleared. **The same actor cannot be assigned to two CPUs, and a new assignment cannot displace an occupied CPU.** Delaying a wakeup leaves the reservation in place.

| Evidence | What was checked |
|---|---|
| [TLA+](kernel/model/Claim.tla) | TLC explored all 17 reachable states for two actors and two worker CPUs. Removing the actor check allowed the same actor on both CPUs. Removing the CPU check let one actor replace the other on a busy CPU. |
| [Lean](kernel/model/Claim.lean) | `Keel.Claim.exclusive` proves both directions of uniqueness for arbitrary CPU and actor types. Starting with no assignments, any finite sequence of guarded claims and matching releases preserves exclusivity. Lean reports no axiom dependencies. |
| [SPARK](kernel/initial/machine.adb) | GNATprove checks that a successful `Send` from CPU 0 selects an idle worker and an authorized ready actor, marks it running and bounds its turn by available credit. A refusal preserves other assignments. Detached `Stop` clears the worker assignment and preserves other actors and CPUs. |
| [Guest regression](native/initial/parallel.adb) | A busy actor on a free CPU and a ready actor on a busy CPU both return `Busy`. Independent turns can overlap. |

The model covers remote turns of leaf actors. It treats a nonzero worker deadline as a reservation, assumes the trap lock serializes updates and abstracts away instruction execution, nested calls and actor reuse. The mapping from the implementation to the model is a review argument. No proof here establishes the lock implementation, delivery of interrupts or system-wide safety.

Run from the project root after toolchain setup.

```sh
./check-models.sh
./kernel/initial/prove.sh
./fnl native/initial/run.fnl tcg --parallel
```

The [coverage check](kernel/initial/check-coverage.fnl) examines GNATprove reports for Machine, Grants, Regions and Pages. It flags skipped proofs and missing SPARK coverage for reported kernel declarations. Four imports have specifications only. The assembly implements `Fresh_Memory`, `Seal_Image`, `Invalidate` and `Wake` in [entry.S](kernel/initial/entry.S).

## Losing a CPU during a turn

The next scheduling experiments use the [clerk guest](LOADER.md) and its own dispatcher. Its checkpoint protocol can replace a lost turn. The [desktop queue](#desktop-work-stealing) only transfers work between turns.

[Fence.tla](native/model/Fence.tla) starts with one committed turn. Either of the next two turns can be interrupted by a revocation. The old CPU can stay away forever or return before or after settlement. The model checks that only committed turns consume credit, revocation restores the checkpoint, the old reply cannot publish and memory stays pinned until retirement. With weak fairness of the surviving execution steps, settlement does not require the old CPU to come back. TLC explored **51 distinct states**. The five [negative tests](build/verification/native.log) accept a stale reply, copy dirty state, bill the abandoned turn, replenish the grant or recycle the slot too soon.

The [Lean theorem `fencedBill`](native/model/Migration.lean) gives the same bill for a committed prefix followed by proposals under the new generation as for the prefix plus a replacement using only the remaining credit with all proposals for the fenced generation deleted. It assumes exclusive, monotonically advancing generations and authentic stop samples.

[The guest fixture](native/outage.S) interposes on a marked actor trap just before entering Keel's handler. [The tests](native/outage.fnl) exercise a real virtual CPU power-off, stale reads and replies, original grant exhaustion, admission under quarantine and [cold receipt recovery](native/reopen-outage.fnl). The fault model assumes working shared memory and progress by the surviving dispatchers. It does not prove recovery from failure inside Keel, ARM memory ordering or an exactly-once guarantee for arbitrary external effects.

## Stealing a queued turn

The clerk scheduler uses a delay before stealing. [Steal.tla](native/model/Steal.tla) starts when the queue delay has elapsed. Three CPUs can retain proposals for a clerk with three turns. One CPU can finish several turns while another holds an old proposal. TLC visited **302 distinct states**. The model separates claiming the frame, stopping it and recording the next queue. It checks the original generation, placement, one debit and one step per winning stop, and that release waits for all readers. It checks completion under weak fairness of the next step. Five [negative tests](build/verification/native.log) refresh an old token, overwrite placement on a miss, charge a miss, release early or restart a saved computation.

The [Lean theorem `noReplay`](native/model/Migration.lean) covers an arbitrary list of later proposals. After a win, removing all later proposals for that generation preserves every sponsor's capped bill. The theorem assumes a serial order at the atomic claim and a generation that advances without wrapping.

[The live test](native/steal.fnl) measures a stolen turn inside an actual stalled call. [Cold collection and an eight-clerk run](native/reopen-steal.fnl) check retained reads, bills and policy calls. [The barrier test](native/race.fnl) submits the same saved generation twice, including across slot reuse and exhaustion. It synchronizes the target counter tick in EL0. It cannot force simultaneous physical instruction issue. These checks do not prove ARM memory ordering, timer delivery or survival of a failed CPU.

## Independent scheduling on four CPUs

The [clerk policy model](native/model/PerCPU.tla) has four CPUs, each with a pending turn, a primary decision and a possible retry on a private standby. A CPU may remain inside a decision while its peers enter or leave theirs. TLC explored **4,096 distinct states**. It checked that a ready CPU can enter, only a failed CPU promotes its standby, each call bills the right account and all turns finish under weak fairness of the next step. [Three mutations](build/verification/native.log) expose a shared lock, a system-wide promotion and a debit to a peer. The model assumes a standby can reply. The separate deadline model below covers two failures.

[The Lean theorem `concurrentBill`](native/model/Migration.lean) proves that any interleaving preserving the order of two interval lists bills a ticket the smaller of its cap and its total measured use across both lists. The theorem assumes authentic, unique intervals and immutable ticket identities.

[The guest test](native/percpu.fnl) runs on 4–36 CPUs with four local scheduler pairs and a shared policy for additional CPUs. It compares raw call intervals to clerk dispatch times, checks that each of three peers starts new work during a fourth CPU's stalled call, and reconciles successful decision ticks and unused reservations. [The restart test](native/reopen-percpu.fnl) also fills the shared pair and uses the last slot to replace a local scheduler. It checks the detached worker's bills after reopening. Virtual counter overlap is evidence about guest execution. It does not prove physical core affinity, interrupt latency, fair load balancing or the memory ordering of the implementation.

## Decision deadlines and backup promotion

[Deadline.tla](native/model/Deadline.tla) checks a primary, a separately funded standby and resident fallback over three clerk turns. TLC explored **31 distinct states** including replies exactly at the limit, timer overshoot and a standby grant shorter than its deadline. It checked completion under weak fairness of the next step. This assumes each attempt eventually returns or times out. [Four mutations](build/verification/native.log) catch charging beyond the call limit, committing a late answer, skipping the standby and billing a waiting clerk.

[Migration.lean](native/model/Migration.lean) now also checks two arithmetic properties for arbitrary natural tick counts. After a missed deadline the capped debit plus the unused balance equals the original credit. When the remaining grant is shorter and runs out first, the debit equals that remainder.

[The native test](native/deadline.fnl) runs a scheduler through 16 successful decisions and then an infinite loop. It checks the actual final interval, returned credit, single-boot handoff, reverse migration, all eight results and a double failure. [Cold reopen](native/reopen-deadline.fnl) reconciles the detached receipts. The model and proofs do not establish an upper bound on interrupt latency or prove implementation correctness.

## Live scheduler replacement

[Scheduler.tla](native/model/Scheduler.tla) covers two service grants, one clerk with two turns, a replacement and a resident fallback. A turn committed before a switch may finish afterward. The model allows the timer to overshoot the remaining service grant. TLC visited **34 distinct states**. [Four counterexamples](build/verification/native.log) detect switching during a decision, charging the clerk for policy execution, leaving a depleted service selected and dropping an already committed turn.

The `separatePolicies` theorem in [Migration.lean](native/model/Migration.lean) shows that deleting every service interval from a finite trace preserves a clerk's charge when its ticket is distinct from all service tickets. It relies on accurate assignment of tickets to intervals. The bounded model checks safety, with a serialized decision and an abstract timer. Neither check proves progress or the physical delivery of a timer interrupt.

[The native test](native/policy.fnl) checks the live handoff in each of eight clerk traces, sponsor accounting, rejected replacements, actual preemption of an infinite loop and recovery from a service protocol error. [Reopening](native/reopen-policy.fnl) checks that a detached worker settled both grants and that collecting an old clerk cannot overwrite newer work.

## Time slicing and migration

[Migration.tla](native/model/Migration.tla) explores three jobs sharing two CPUs. A CPU can observe a ready generation and then stall while its peer claims the job, charges a slice and makes it ready again. The model checks exclusive execution, fresh claims, conservation per sponsor and bounded charges, including timer overshoot. TLC explored **5,867 distinct states**. [Five mutations](build/verification/native.log) produced the intended counterexamples.

| Deliberate fault | What fails |
|---|---|
| Double claim | Both CPUs run the same clerk |
| Stale resume | A CPU starts from a generation that another CPU already consumed |
| Debit another sponsor | That sponsor's debit no longer matches its remaining credit |
| Reset the grant | A resumed job regains its spent credit |
| Bill queue time | The sponsor pays for time outside the dispatched interval |

[Migration.lean](native/model/Migration.lean) checks any finite list of reported intervals. For each immutable ticket, the accumulated debit plus the remainder equals the original grant. The debit is the smaller of that grant and the sum of the ticket's interval lengths. Other tickets contribute zero. CPU reassignment and shifts of the intervals that preserve their lengths leave the debit unchanged. These four results and the service separation result report no axiom dependencies.

The model treats a stop, debit and new offer as one visible transition. It assumes distinct sponsors, fixed tickets, no counter wrap and no crash. It checks safety within those bounds. The arithmetic proof assumes authentic, unique reports. Neither result proves fairness, interrupt delivery, ARM memory ordering, the implementation or the full eight-job state space. [The guest check](native/eight.fnl) runs eight real ELFs on four virtual CPUs, checks disjoint CPU intervals, reconciles receipts with SQLite and exercises independent exhaustion.

## What multicore changes

| Race | Observation from an injected defect | Required property |
|---|---|---|
| [Revocation against remote execution](build/verification/quorum.log) | An immediate refund makes remote credit available while the worker can still spend it. | Reserve running time until a trusted stop report. A queued caller can be refunded once it loses the right to start. |
| [Cancellation against reply](build/verification/duplex.log) | Overwriting the decision admits two winners. Reusing an old report can settle the next call. | One winning outcome and one collection for the matching generation. |
| [Two callers claim a passive actor](build/verification/passive.log) | Both CPUs can activate the actor, or execute one request against another grant. | Serialize ownership and keep charges attached to the active request. |
| [Priority withdrawal and delayed delivery](build/verification/inversion.log) | An old interrupt can disrupt another slice. Dropping every boost also harms a remaining urgent caller. | Check the execution epoch and recompute policy from current dependencies. |
| [Two writers and a scheduler](build/verification/coalesce.log) | A stale store resurrects a canceled caller. Checking before committing leaves a gap for another cancellation. | Publish withdrawals atomically and validate the observed version in the dispatch commit. |
| [Helping a stalled sender](coalesce/HELPING.md) | An exclusive sender can stall after its check. A second physical write can arrive during a later slice. | Permit help and consume each pending notification once. Preserve the timer on an empty interrupt. |

The [SplitCommit trace](build/coalesce/model/SplitCommit.log) illustrates the difference between a snapshot and a reservation. CPU 0 reads the outstanding calls and checks its version. CPU 3 withdraws after that check. The broken commit still succeeds. The guest's [conditional store](coalesce/entry.S#L62) compares the entire proposed starting state, and the [SPARK transition](coalesce/domain.adb) rejects the old version on recomputation.

The [LoseWake trace](build/coalesce/model/LoseWake.log) shows why combining notifications has a boundary. If the scheduler has consumed the first notice and resumed the build, the second withdrawal must be able to signal again. The [open HVF runs](build/coalesce/hvf.log) exercised both one- and two-interrupt executions.

## Policy service

The [scheduler experiment](policy/README.md) adds a sixth address space and an independent time reserve. [GNATprove](build/policy/proof.log) discharged 69 checks in the service project including the shared Pages package. The [contracts](policy/service.ads) check the debit ceiling and user permissions over the image. The [guest tests](policy/check.lua) exercise timer preemption, stale snapshots, fallback and conservation of client budgets. The [guarded supervisor](policy/GUARD.md) adds a separately funded successor in a seventh address space. The [Guard model](policy/model/Guard.tla) covers bounded handoff, debit during polling, blocked time, late dispatch and preserving a held loan. [Four failing variants](build/verification/policy.log) exercise the assumptions. The model abstracts the timer and does not prove assembly correctness. The Lean results have separate scopes.

## External recovery

[External supervision](relief/README.md) joins a replacement template and its grant in a single conditional store. The [Relief model](relief/model/Relief.tla) checks 72 states and finds [four expected counterexamples](build/verification/relief.log). [GNATprove](build/relief/proof.log) discharged 93 checks including shared service and page code. The [hosted TCP test](spaces/README.md) exercises event delivery separately. It uses a single log authority and makes no distributed election claim.

## Ledger Space

Run `./sql/build.sh`, `./spaces/repl.sh --build` and `./fnl spaces/check-deposits.fnl hvf` or substitute `tcg`. The [same Fennel sequence](spaces/deposits.fnl) ran against hosted SQLite and both guest modes. Each run credited 100 ms, compacted, reused the name for 40 ms and rejected the original request before and after reuse. A fresh collection received only the database or virtual disk. After another compaction the [test](spaces/check-deposits.fnl) verified one 140 ms opening balance, a separate untouched payer and SQLite integrity. It also interrupted a hosted cut before the generation update and raced four hosted writers. Only one new credit committed.

The [loss test](spaces/check-deposits.fnl) discards a hosted reply and aborts another insert. It sends the guest one complete request and one truncated request, then leaves the reply unread. Another client compacts twice and reuses the name. After a cold reboot the depositor can distinguish `committed` from `not-committed` and an amount conflict. The test checks an empty generation, restricted access, blocked premature retirement, the surviving total and the stored receipt rows. Retirement yields `unknown` for both old outcomes and a stale retry still cannot credit the account.

Run `./fnl spaces/check-acks.fnl hvf` or substitute `tcg`. The [acknowledgement test](spaces/acknowledge.fnl) uses the same actor namespaces over five cold starts. Two actors submit one 100 ms deposit. One goes offline while a second generation is credited and reclaimed. The [harness](spaces/check-acks.fnl) reads SQLite between boots to confirm the older records survive until the last acknowledgement, then disappear. It checks the per-actor limit on both backends. Hosted checks also interrupt the last acknowledgement, race two acknowledgements against compaction across eight generations, upgrade an untracked deposit and fill all 256 registrations.

`./storage/prove.sh` discharged 27 checks for the [grant](storage/grants.ads) and [acknowledgement](storage/reconciliation.ads) policies, including limits on new registrations and the requirement for the last matching acknowledgement before release. The grant checks cover generation mismatch, duplicate names, safe addition within SQLite's signed range and the requirement for a complete closed generation before reporting `not-committed`. This proof assumes the supplied snapshot. The same script checks SPARK legality of the [adapters](storage/receipt_adapters.gpr). It leaves the SQLite and console imports outside the proof. SQLite atomicity, binding checks and transport are tested separately. The [desktop test](display/check-reopen.fnl) compacts between boots and again between painting a Funding offer and clicking Apply. Neither the startup deposit nor the old click creates credit.

## Guest SQLite

The [SQL crash test](sql/reboot.fnl) passed under HVF and TCG without a hosted ledger. It checks bootstrap with two empty application grants, settlement on reboot, duplicate and conflicting references, outstanding holds after a kill, and opening an older one-MiB volume. It inspects both halves of the virtual disk, kills QEMU with uncommitted pages in the database and verifies rollback in a fresh guest. A second kill checks an acknowledged commit. The suite also checks budget exhaustion and continuation, separate driver credit, full-volume rollback and rejection of damaged journal metadata. [Scope and commands](sql/README.md#kill-a-guest-mid-transaction) describe the sector and host assumptions. The existing SPARK driver proofs do not cover the C VFS or SQLite.

## Native program disk

[GNATprove](build/verification/guest-volume-proof.log) discharged **129 checks** across the disk service and the SQL hub and front end. The [transition contract](disk/programs.ads) protects parent data, fork ancestry and grant state from editor writes. A refused editor request outside the grant returns no program data. These statements assume the correct endpoint classification. Proofs leave the boot mappings, imported assembly, concurrent device behavior and persistent write ordering outside their scope.

[HVF and TCG](build/disk/check.log) passed the [disk tests](disk/reboot.fnl). The test copies the raw image at acknowledgement while the guest is running, then boots a new collection with only those bytes. The [Fennel test](disk/check.fnl) exercises denied access, stale writes, persistent revocation, owner publication and a parent conflict. The recovered program returns 42 in a separate formula guest. The interruption test combines two real snapshots to model the point between flushes. Corruption tests clear or damage the selector and damage the active payload. These tests do not simulate physical media failure or guarantee recovery of a torn selector.

## Live surfaces

The [display project](display/display.gpr) discharged **545 GNATprove checks** across both profiles, including the editable sketch, the [UTC client](display/utc.adb) and the shared clock face. They cover data flow, initialization, bounds, arithmetic and contracts including [program input profiles](display/live/compositor.adb) and [the lookup result for missing keys](display/live/space_station.ads). The [Space contracts](spaces/guest_spaces.ads) include rejection of stale stamps without mutation, withdrawal on a newer lifecycle and preservation of other keys. Imported memory operations and calls into the native runtime are assumed. The proof leaves concurrent publication, boot mappings, device behavior, visual output, timekeeping and the host outside its scope.

The [live load test](display/load.fnl) checks compiler binding, an optional Ada specification, retained source and ELF after a failed build, stale inputs and rebuilding from a compacted program fork. It rejects an invalid ELF on vacant and retired channels, loads the UTC clock and verifies a fourth client gets `:full`. A restart uses the previous accepted image even after a rebind. The [driver](display/check-grants.fnl) compares both ledger fingerprints with hashes of the compiled bytes, advances the simulation and crosses UTC midnight while local time goes from 15:59:59 to 16:00:00. Missing time sources retire the clock without a fabricated result. These checks passed with four HVF CPUs and six TCG CPUs. The [window test](display/tour.fnl) checked all three advancing clients in one guest and compared the scaled pictures with Drawterm readback on four and ten HVF CPUs. It also edits the UTC label in the source Space and checks the replacement actor draws the new color. [Window capture](build/display/three-surfaces.png).

The [reopen test](display/check-reopen.fnl) starts three four-CPU HVF guests in separate Drawterm windows on one private collection. It edits and compacts a UTC clock fork, saves an unfinished edit in another fork and removes the compiler binding. The second guest draws the same amber lettering with the cross-compiler blocked. The test compares both receipts with the saved ELF, checks that the journals stayed unchanged, rejects an old handle and a replayed grant, and verifies a single initial deposit per sponsor with no remaining holds after shutdown. On the third boot it exhausts the compositor with live clients, checks the Drawterm warning, both the funded and busy responses and the failed Station read. It then ties up the available credit and uses Drawterm mouse events to deposit funds and grant CPU time while a Fennel expression is incomplete. The deposit alone leaves the compositor stopped. One display grant restores all three surfaces and Station with the same client grants. The test finishes the expression, rejects a delayed click for a replaced client, switches payers and checks the UTC clock's new sponsor. [Funding panel readback](build/display/funding.png).

The [fork test](display/discovery.fnl) installs a second clock on a retired channel and restores the sketch. It checks the input profile, denied stale handles, separate grants and correct ownership of earlier Station events. The [ledger check](display/check-grants.fnl) compares the recorded actor and ELF digest with the requested clock. The [Drawterm test](display/tour.fnl) checks the actual rectangles after moving a clock, then reads back two identical clock pictures and observes both frame counters advance.

The [brief provider](display/fixtures/brief.adb) exits on its second frame. On restart it sends the first generation's offer and a result of 99 through its original endpoint. The [live test](display/check-live.fnl) checks final credit settlement, the deletion of both records, refusal of both delayed messages and acceptance of a new result. It cycles through 14 generations and checks that the compacted Station retains the other client and an ordered suffix. Both four-CPU HVF and six-CPU TCG ran this test.

[Fennel discovery checks](display/discovery.fnl) exercise both live clients, descriptions, a zero value, inaccessible and absent keys, and a hosted callback with the same name as a guest. The [launcher test](display/check-grants.fnl) links the sketch separately and checks its first sky pixel. The [guest test](display/check-live.fnl) checks that querying one parked client leaves its peer's budget untouched and an earlier generation's query cannot reach a replacement.

The [live test](display/check-live.fnl) passed on [HVF and TCG](build/display/live-test.log). It exhausted each actor in turn, checked continued progress or a joint pause as appropriate, compared the resumed particle image byte for byte with an uninterrupted replay at the same step and verified fourteen settled grants with no holds. It also restarted both clients, injected stale controls and drawing requests and compared the first new simulation frame with a fresh boot. The restart checks exercise the display protocol. They do not establish delivery guarantees for other actor protocols. [The window test](display/tour.fnl) also checked rejected sharing, withdrawal, Ctrl-K, Return and Drawterm readback. The [live build](display/live-build.sh) uses the audited single-actor kernel. The separate network kernel remains in the networking, disk and SQL profiles.

## Drawing over vsock

The same proof run includes shared Pages, the [boot extension](display/board.ads), pixel generation, ticket-to-coordinate bounds, queue arithmetic and checks in the vsock service. The proof assumes the [assembly interface](display/registers.ads) and hardware read widths. It does not establish device behavior, DMA confinement, progress, the meaning of the color bytes or correctness of the host. [Proof output](build/display/checked.log).

The [boundary tests](display/check.fnl) reject malformed rows and ELF segments. The [interactive test](display/tour.fnl) checks the actual VZ stream, two surfaces and full-screen readback. A separate local test linked an app-local Cocoa Return event into a temporary Drawterm build and observed `(* 6 7)` produce 42 through `/dev/kbd` and the Fennel REPL. [The two-Mac monitor](build/net/display-pair.log) also passed after sharing the 9P connection code.

## Tickless dispatch credit

[Allowance.tla](net/model/Allowance.tla) explores three arrivals, one ordinary unit of credit, two reserve units and up to three elapsed periods per observation. [TLC](build/net/model/Allowance.log) checked **261 distinct states**. [Five mutations](build/verification/net.log) arm an idle tick, spend reserve on dispatch, refill twice, bank missed periods or omit the alarm. Progress assumes weak fairness of the next action. The model treats wakeup and accounting as atomic and abstracts the counter, multiple dispatchers, timer delivery and time spent in a scan.

[The native experiment](native/system.fnl) checks stale and repeated requests, all eight suspended grants, exhaustion of both accounts, UDP recovery and sleeping through three periods with an unchanged timed-wait count. [HVF and TCG](build/net/system-suite.log) passed on 4 and 36 CPUs. The [two-Mac run](build/net/system-drawterm.log) used a 10-CPU sender and a 36-CPU receiver, checked delivery across both budget stops and compared the full final Drawterm framebuffer with the Mac renderer's bytes.

## Configurable CPUs and interrupt targeting

[Affinity.lean](net/model/Affinity.lean) decodes the SGI group and target bit against the affinity used for PSCI startup. It checks all 1,296 destination and recipient pairs for the 36 slots. Exactly the intended recipient matches, including across CPUs 15/16 and 31/32. Every smaller supported guest uses a prefix of that same mapping. This establishes the encoding property under the QEMU virt topology assumption. It does not verify the assembly, GIC hardware or delivery timing.

The [SMP test](native/smp.fnl) passed on HVF and TCG. It checks a sponsored migration from CPU 1 to 0 to 35 to 0, the loaded policy limit, replacement while full and reading that bill on a five-CPU boot. With `CADET_SWEEP=1`, [HVF](build/net/smp-sweep-hvf.log) and [TCG](build/net/smp-sweep-tcg.log) both observed all 33 sizes from 4 to 36 in untimed waits. The [eight-clerk test](native/eight.fnl) checked migration and charges on 4, 10 and 36 vCPUs under both backends. The [two-Mac run](build/net/stud1-smp-final.log) checked every dispatcher's clerk receipt, an IPI on every secondary, and zero timed waits on both guests. The [17-to-33 TCG run](build/net/smp-tcg.log) also crossed both group boundaries.

## UDP between guests

### Resident Station

**A reply may reach only the still-attached client that sent its request, at most once.** The [host switch](net/carrier.fnl) assigns each request a fresh virtual Ethernet return address. Its lifetime ends on reply or detach. The receiver uses one Keel boot for all clients. Routing is a host relay operation. The guest receives ordinary Ethernet frames.

* [Routes.tla](net/model/Routes.tla) checked [338 states](build/net/model/Routes.log) with two overlapping clients, a replacement, arbitrary reply order and up to four requests. Reusing a return address, retaining a detached route and crossing routes all violated the invariant. [Routes.lean](net/model/Routes.lean) proves address uniqueness and exclusion of late replies from empty or freshly reassigned slots. These results assume monotonic allocation, a guest returning the supplied address, and correct association of each host socket with its client. They do not establish eventual delivery or peer authentication.
* [The deterministic test](net/check-switch.fnl) puts two requests from the same virtual IP and port in flight. It reverses replies, replaces a client, delivers a stale reply and a duplicate, and exercises counter exhaustion. The [SPARK checks](build/verification/resident-proof.log) cover 94 network obligations including [UDP bounds](net/datagrams.ads) on each guest. The Fennel switch, SSH console, C actors and device are outside the SPARK proof.
* The [first LAN run](build/verification/resident-lan.log) and [second run](build/verification/resident-reconnect.log) each exercised two independent four-CPU Cadet guests on one sending Mac. The remote 36-CPU receiver recorded two requests in flight at once. Both clients detached after 12 checked exchanges each. A third client got 12 replies from the same boot and PID. The second run also closed an attachment without a detach command. All client slots were released. Guest actor balances held steady with no clients. This tests connection loss at the control pipe, without disabling the laptop's network interface.
* Between these runs a [10-CPU Drawterm session](build/verification/resident-gui.log) used the same Station for four requests alongside three surfaces. [See the capture](build/display/udp-station.png) and [repeat the test](net/PAIR.md#keep-a-station-running).

### Session-scoped peers

**Drawterm on the LAN.** The [10-to-36 CPU run](build/verification/desktop-lan.log) used one HVF guest per Mac. The local guest ran two clocks and the simulation [alongside the prompt](build/display/udp-lan.png). The remote application handled two uppercase requests, an empty echo and a 1,472-byte binary echo. Both relays agreed on counts and cumulative frame CRCs in both directions. The receiver reported NIC interrupts, application CPU use and zero held time after shutdown. The [loopback loss test](display/lan.fnl) withheld the third reply from the client's NIC. The sender stayed pending with two completions, no new send, responsive Station reads and advancing graphics. [Reproduce the checks](net/PAIR.md#connect-a-live-desktop).

**A guest receives a whole frame from one sequence or no frame.** [Carrier.tla](net/model/Carrier.tla) covers two successive two-piece frames, duplicates, either arrival order and loss. [TLC](build/net/model/Carrier.log) explored seven states. Accepting an old piece, counting a duplicate as the other piece and retaining an old prefix all broke the invariant. [Carrier.lean](net/model/Carrier.lean) bounds the two pieces and proves that concatenating the prefix and suffix in order preserves the bytes. [check-carrier.fnl](net/check-carrier.fnl) exercises all 1,455 supported frame lengths against the Fennel receiver implementation. The [SPARK datagram contract](net/datagrams.ads) bounds the inner UDP segment after reassembly. [GNATprove](build/verification/udp-prove.log) discharged 97 network checks. These results assume a single outstanding call, intact parts and a fresh session. The proofs do not verify the host adapters, the device model or delivery over the LAN.

[Pair.tla](net/model/Pair.tla) follows one datagram through delivery or loss on either leg, receiver suspension, renewal, a possible stale reply and up to two caller polls. [TLC](build/net/model/Pair.log) checked **54 distinct states**. Five [negative variants](build/verification/net.log) infer remote exhaustion from silence, repeat a send on a poll, permit an unfunded reply, lose a frozen request or accept a late response to a previous request. Progress assumes weak fairness, eventual renewal for a retained request and a single outstanding call. Loss permits the caller to stay pending.

The [two-guest test](net/PAIR.md) ran with local HVF and TCG, and with HVF across two Apple Silicon Macs. The [two-Mac run](build/net/stud1-pair-final.log) checked one retained request, a binary echo, a dropped request, independent clerk receipts, both guests' untimed waits and all sponsor refunds. [Two](build/net/stud1-parallel-1.log) [pairs](build/net/stud1-parallel-2.log) also overlapped on the same machines. This assigned eight virtual CPUs per Mac across two VMs. It does not measure simultaneous physical core use. The linked 12,049-byte `.kernel` section matched the preceding native build at `ea97b58`. The issuer and actor programs changed.

## Renewing a live network actor

[Refuel.tla](net/model/Refuel.tla) covers one packet and two grants. The first expires immediately before or after a signal. The model interleaves renewal with a duplicate request, delivery, collection and an independent clerk. [TLC](build/net/model/Refuel.log) explored **82 distinct states**. Five [negative variants](build/verification/net.log) run before reservation, issue a duplicate, skip a pending call, repeat a completed signal or refund a spent tick. Progress assumes eventual funding, functioning transport and weak fairness of the next action.

[Lean’s `renewedGrant`](native/model/Migration.lean) shows that for an exhausted first grant and a second trace, the two capped charges plus the second refund equal the sum of both grants. The theorem assumes independent, accurately attributed traces and counts guest ticks before conversion to nanoseconds.

The [live test](net/refuel.fnl) gives each actor its own 1 ms allowance, drives real UDP requests, checks idle waits and sponsor isolation during depletion, runs a clerk and collects replies after refueling. [A second REPL](net/refuel-reopen.fnl) checks refunds and refuses a duplicate grant on a new boot. It then closes the connection with an actor still exhausted and checks that no balance remains held. These tests passed on [local HVF and TCG](build/net/refuel-suite.log) and a [second Apple Silicon Mac using HVF](build/net/stud1-final.log). [Disconnect tests](native/detach.sh) cover explicit close and abrupt client exit with a clerk and a funded NIC. These results do not establish device recovery after VM failure or prove the C implementation.

## Shared REPL and network guest

[Session.tla](net/model/Session.tla) interleaves a clerk with one packet, a status request and a disconnect. The clerk has attempt ID 8. Its complemented completion tag is also the network status marker. The issuer prefixes a control frame with zero to distinguish the two. [TLC](build/net/model/Session.log) checked 26 distinct states. Four [negative variants](build/verification/net.log) confuse the two tags, freeze the guest when clerk work runs out, reuse a device root or stop at disconnect before settlement. The model assumes whole frames, one healthy device and weak fairness of the next step.

The [live test](net/repl.fnl) checks the boot identifier, PID, packet count, grant balances and guest timestamps over one connection per accelerator. The worker handles Ethernet independently of the serial stream. A UDP request and its reply fit between two counter readings inside the lifetime of a sponsored clerk. The test fills all eight clerk slots and checks that another UDP exchange completes while clerk work remains live. It also installs a clerk scheduler with no clerk work and verifies that packets incur zero scheduler calls and zero charge. [Clean build results](build/net/combined-check.log) include the regular native regressions. The separate [disconnect test](native/detach.sh) compares charges with the sum of dispatched intervals after the REPL process exits.

## Serial input without an idle timer

[Idle.tla](net/model/Idle.tla) starts with no work. Two commands request receipts for a frame, which can finish at any point. An interrupt or completion can race the serial service as it yields. With weak fairness of the next step, both requests receive replies after the frame retires and the issuer can go idle with its line armed. [TLC](build/net/model/Idle.log) explored **73 distinct states**. Four [negative runs](build/verification/net.log) lose a concurrent visit, forget to rearm, miss a byte queued under the mask or return an unearned receipt.

[Idle.lean](net/model/Idle.lean) checks any finite number of visit requests arriving before and after one release attempt. With no requests there is no further visit. Otherwise exactly one CPU has the obligation to revisit the issuer. These checks assume ordered atomic operations, eventual interrupt delivery and a working owner. They abstract device registers, the time to drain a FIFO, and processor failure.

The [live test](net/stack-peer.inc) separately checks that the UART and NIC each find all online CPUs in untimed waits. It queues two commands before sending an ARP frame and requires both replies in order. The guest counts the number of timed waits requested and reports the overlap of its four untimed waits at interrupt delivery. These are guest-side observations. The [host CPU measurements](net/STACK.md#measure-a-remote-wakeup) use macOS process accounting.

## Interprocessor wakeups

[Wake.tla](net/model/Wake.tla) follows one parked actor moving to a new queue, two posts and a possible stale interrupt. TLC explored **60 distinct states**. With weak fairness of the next step and no fallback timer, the CPU reaches a ready turn and sends at most one new interrupt. [Four mutations](build/verification/net.log) miss the post before placement, sleep through an early post, omit the required IPI or run solely on a stale interrupt.

[Wake.lean](net/model/Wake.lean) considers arbitrary numbers of queue notifications on either side of a single idle transition. For any nonempty burst, the CPU must rescan. Exactly one interrupt is requested if the first notification follows the decision to sleep, otherwise zero. The proof assumes ordered atomic transitions and abstracts physical delivery and timing.

The [live test](net/stack-peer.inc) checks interrupt reception on every online CPU in a full stack run. The [benchmark](net/STACK.md#measure-a-remote-wakeup) also counts IPIs during the timed traffic, checks the timer controls receive none, and compares actor charges during quiet intervals. These results do not establish a hard latency bound.

## Network sleep and accounting

[Sleep.tla](net/model/Sleep.tla) models a level interrupt, a software signal sharing the same latch, an empty check racing a wait, and two packets, one unbound and one accepted. TLC explored **206 distinct states**. Under weak fairness of the next step, both packets drain and the actor can park again. [Four negative runs](build/verification/net.log) lose an early notification, omit rearming, bill a parked actor or charge the application before admission.

[Sleep.lean](net/model/Sleep.lean) proves that removing every idle interval preserves both remaining balances and that application credit depends only on the initial grant and application turns. Each interface subgrant is independent. The proofs assume correctly labelled execution intervals. These models do not cover interrupt latency, device ordering or the implementation of the atomic operations.

The [peer](net/stack-peer.inc) sampled parked grants in 12 fresh HVF boots and 12 TCG boots. Each stayed idle longer than either allocation, received an unsolicited unbound datagram, answered ARP and a bound UDP request, then went quiet again. The check requires zero idle debit, a device interrupt for each exchange and the exact set of charged actors. It also compares individual execution intervals to final Keel receipts and reconciles both sponsors. [The walkthrough](net/STACK.md#who-pays-for-an-unsolicited-packet) explains excluded system overhead.

## Native HTTP experiment

**Invariant.** For one admitted connection, dispatch at most one HTTP request. The first accepted request bytes select a revision. A publication must leave every pinned snapshot intact. After dispatch, duplicate segments reuse the cached reply. Another connection has its own cache. Each transmitted payload must fit the peer's advertised window, negotiated MSS and remaining response. A published revision must be committed before exposure. Recovery selects the committed parent even if the draft is newer. When the REPL runs out of credit, the last committed parent must remain visible to HTTP. The terminal must never replay the previous response. Editing the REPL Space must preserve the website. A switch must preserve both definition sets and their revisions. Recovery must load the committed selection. Every saved function reachable from a selected definition must have the same source in the candidate and the checked fork. A rejected merge leaves the parent unchanged. A NIC descriptor must stay inside its granted pool.

| Evidence | Scope |
|---|---|
| [SPARK](net/web/prove.sh) | GNATprove discharged 447 checks across 14 units. [Publish](net/web/web_sites.ads) advances the revision while preserving pinned pages or leaves the state unchanged. [Serve](net/web/web_store.adb) only advances the exposed version with successful status and the parent revision. `Definitions` preserves the site record and served revision. `Choose` preserves both definition records while advancing the sequence and setting the active flag. `Merge` proves a change requires the checked parent and fork revisions, a matching base and the named fork. Rejection preserves the environment. Other checks include frame and device bounds, cached replies, journal operations and authorization for program edits. The script checks coverage of 22 named bodies. |
| [TLA+](net/model/Web.tla) | TLC explored 384 states with two admitted streams, split requests, four revisions and windows of zero to two units. Using the latest page at dispatch or rewriting a cached response violated `Pinned`. Accepting the wrong part, invoking twice, swapping responses and overrunning the window each violated the expected invariant. |
| [Journal model](net/model/WebDisk.tla) | TLC explored 314 states including crashes and exhaustion after commit. Early exposure, premature acknowledgement, restoring a private draft and requiring a terminal reply before refreshing HTTP each broke the expected invariant. |
| [Environment model](net/model/WebEnv.tla) | TLC explored 22 states for a fork edit, switch, crash and recovery. Installing early or forgetting the selection broke `Selected`. Editing the parent or replaying publication during boot broke `Isolated`. |
| [Merge model](net/model/WebMerge.tla) | TLC explored 95 states for a three-function chain, including edits between validation and commit. Checking only direct dependencies or skipping either revision check violated `Fresh`. Rejections preserved the current parent. |
| [Lean](net/model/Web.lean) | Staging preserves the recovered parent. Changing the selector recovers the new parent. An old prompt sequence contributes no reply and leaves the new parent visible. `switchDurable` restores the selected fork after commit. `keepUnselected` preserves every unselected key in an abstract merge. `mergeDependencies` proves source equality along arbitrary dependency paths given complete compiler references, a closed visited set and matching unselected helpers. Four other theorems cover pinned cells, single dispatch, independent replies and payload bounds. Lean reported no axiom dependencies. |
| [Apple guest](net/web/run.fnl) | Four and ten vCPUs. A guest Fennel function survived parse, compile and runtime errors and published revision 14 while a slow request retained 13. The harness killed the VM after a merge and a newer private edit. The next guest served 17, recovered draft 18, and rejected its merge over 19. Reboot also recovered the selected REPL fork and its helper. The guest rejected a stale `:title` before installing it, followed a dependency through an unchanged helper, accepted lexical shadowing and cycles, and published 19 from a joint merge. An endless loop after commit exhausted the REPL grant without a prompt. Curl still received 20. The test checked all seven CPU receipts. |

The [guest Lua port](net/web/repl.c), [source loader, dependency analysis and key selection](net/web/environment.lua), compiler, allocator and [protected-call assembly](net/web/unwind.S) are outside the SPARK proof. These checks assume the imported MMIO, shared-memory and actor primitives, the loader, correct hardware ordering and the host's virtual devices, including ordered flushes and an intact selector sector. The crash test kills the VM after acknowledged edits. It does not simulate torn physical writes. The proofs do not establish full TCP or HTTP conformance, timer-driven recovery, isolation of DMA by an IOMMU or a refinement between the models and the executables. The [test instructions and limits](net/web/README.md) describe the private link and the host's role.

## Network message channels

[Channel.tla](net/model/Channel.tla) models one pair of pages with two cells per direction, six requests and one discard. TLC explored **34 distinct states**. The receiver must consume the intended sequence and the sender may have at most two outstanding requests. With weak fairness of the next step all six replies arrive. [Four mutations](build/verification/net.log) expose excess sends, accepting an old sequence, publishing before the payload and omitting the acknowledgement on a drop.

[Channel.reuse](net/model/Channel.lean) proves that for arbitrary natural sequence numbers, each earlier use of the same alternating cell has already been acknowledged if the next send respects the two-credit bound. This assumes in-order acknowledgements and no wraparound. The model assumes cooperative peers. It abstracts publication and does not verify the C code, ARM memory ordering or progress after actor failure.

The [four-CPU peer](net/stack-peer.inc) checked 12 fresh HVF boots and 12 TCG boots. Each exchanged one ARP reply, 12 pings and 18 UDP replies. The peer checked the nine discards through layer counts, verified wire checksums, observed runs on all four virtual CPUs and reconciled per-actor grants. The [walkthrough](net/STACK.md) explains the boundary between the guest and host.

## Device authority and delayed writes

The [EL0 VirtIO experiment](net/README.md) separates the right to issue work from the lifetime of memory already exposed to a device. The [DMA model](net/model/Dma.tla) explored eight states and detected five injected faults. In the early reuse trace, a write is accepted before revocation and lands after the page has been reassigned. The prototype keeps the eight pages pinned until shutdown. The model assumes the SMMU enforces the intended range. The QEMU fault test separately checks a receive write against a protected EL1 page.

GNATprove discharged 97 checks in the [network project](net/net.gpr), including the [UDP receive check](net/datagrams.ads), the loan predicate, the DMA table builder for both guest layouts and shared Pages code. The [two-actor tests](net/README.md#follow-one-packet) exercise the C and assembly handoff separately. The existing DMA models cover the original grant and retirement experiment. The [suite output](build/verification/net.log) records each negative trace. The guest tests do not establish a safe drain, reset or reassignment protocol for real hardware.

## What Lean adds

- [Station.lean](kernel/model/Station.lean) checks disjoint drawing and network channels and isolation of an account from other services’ charges.
- [Device.lean](kernel/model/Device.lean) checks that a pinned device stays with the same execution and a replacement gets no rearm right.
- [Claim.lean](kernel/model/Claim.lean) proves that a CPU holds at most one actor and an actor has at most one CPU in the abstract dispatch model.
- [Queue.lean](kernel/model/Queue.lean) checks exclusive claims and preservation of wakeups during a desktop queue handoff.
- [Service.lean](kernel/model/Service.lean) checks early retries, independent worker charges and replenishment of just one service window.
- [Migration.lean](native/model/Migration.lean) checks clerk billing across slices, concurrent decisions, rejected proposals and replacement after a lost turn. It also covers renewed network grants.
- [Affinity.lean](net/model/Affinity.lean) checks interrupt target selection for the 36 supported CPU slots under the QEMU topology assumption.
- [Allowance.lean](net/model/Allowance.lean) proves that any late observation advances to the first future boundary for a positive period. Any positive number of resets without intervening activity leaves both accounts at their caps. The arithmetic assumes nonwrapping counters.
- [Idle.lean](net/model/Idle.lean) checks responsibility for the next visit when a service yields.
- [Wake.lean](net/model/Wake.lean) checks how notifications coalesce at the transition to idle.
- [Sleep.lean](net/model/Sleep.lean) checks idle intervals and independent application accounting.
- [Channel.lean](net/model/Channel.lean) checks the cell reuse rule for the native message channels.
- [Dma.lean](net/model/Dma.lean) proves that abstract page translation stays within the granted range and that outstanding writes remain confined across retirement for any finite number of pending requests.
- [Delegation.lean](caps/model/Delegation.lean) checks lineage and attenuation at arbitrary depth, invalidation of descendants after a group epoch changes, and preservation of denied revoke authority.
- [Burst.lean](coalesce/model/Burst.lean) reasons over arbitrary finite lists of successfully published withdrawals during one execution without a drain. Removing callers makes the prior version stale, cannot restore a removed caller, and gives exactly one send obligation starting from an empty notification field.

Lean assumes serial publication and unbounded natural revisions in the Burst model. It does not establish the machine implementation of those assumptions. The coalescing guest rejects exhausted counters. Its [136 SPARK checks](build/coalesce/proof.log) cover the executable transition and supporting code. SPARK, TLC and Lean do not prove that the handwritten assembly implements the models, that every ARM memory ordering is correct, or that an interrupt arrives within a deadline.

The [Helping model](coalesce/model/Helping.tla) checks notification progress even when CPU 2 stops after publishing. It assumes weak fairness for CPU 3's help and CPU 0's interrupt delivery. The [exclusive claim trace](build/coalesce/model/Exclusive.log) shows how CPU 2 can block progress by reserving the send. The guest forces a pause and a later resumption. Finding a helper in a deployed system and recovering the stalled caller's budget remain open.
