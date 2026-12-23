# Cadet design principles and experiments

Cadet is a distributed operating system experiment. Keel is its small AArch64 kernel. The guiding question is whether an actor can use the same operations to work with a local or remote service while still knowing when a request might have failed or a reply might have been lost.

## Design choices to carry forward

- **Keep working through disconnection.** An actor with a local copy should be able to do useful work without holding a distributed lock or asking a remote owner for each edit. A local commit belongs to that fork. On reconnection, validate proposed changes against the parent, preserve unresolved work and explain any refusal. [The cost of working offline](spaces/OFFLINE.md) describes the trade-off and its limits.
- **Keep application policy in user space.** Require a reason for every privileged operation. Keel enforces memory isolation, IPC, authority and CPU limits. Actors interpret messages, choose policies and implement services. A new merge rule, program format or billing policy should require no kernel changes. The [kernel source map](kernel/README.md) shows where the current guest draws that line and which decisions are still fixed at build time.
- **Choose placement in user space.** Each CPU can run an independent [EL0 scheduler](native/scheduler.c) with a local fallback. One CPU's deadline miss should leave peer decisions and sponsor accounts alone. Keel enforces exclusive use of a saved context and meters its grant on the CPU that claims it. An interrupted clerk carries its remaining credit to the next CPU. Queue time between slices is free. A replaceable policy gets a grant for its lifetime and a deadline for each decision. If it fails, the [separately funded backup](LOADER.md#give-each-decision-a-deadline) gets the same pending decision. Resident user-space scheduling at the machine owner's expense remains the last resort.
- **Bind services per actor.** The Plan 9 inspiration is binding another machine's `/net` into one process. A Cadet actor should be able to name a network service or compiler locally and let deployment choose the provider. Remote calls still need explicit retry and failure semantics.
- **Treat I/O as messages.** A Space is a place to publish structured facts. Independent readers can observe the same event, filter by interest and resume from their own cursors. Keep the identity of an operation stable across retries.
- **Give old replicas a way back.** After compaction, returning replicas download a consistent snapshot and resume at its cursor. Disconnected edits survive on a fork. The hosted experiment accepts conditional changes to unchanged records and preserves conflicts locally.
- **Account for actual work.** Reserve credit before dispatch. Save the answer with its CPU charge so a retry can finish publication. If a crash loses the measurement, keep the uncertainty visible as a hold. Keep the means of refueling independent of the work that ran out. Restore periodic credit on demand so a quiet machine can sleep through unused periods. [Who pays for CPU time?](BUDGETS.md) describes the machine owner's role.

The hosted REPL saves [each actor's namespace](spaces/REPL.md#fork-a-namespace) in a Space. Forking it copies ordinary bindings. Supervisor grants stay with the issuing namespace. The referenced Spaces remain shared until a binding changes. The native launcher's `program`, `work` and optional `env` bindings select code, data and settings independently. A program Space holds an executable entry for each available architecture. The guest currently runs AArch64.

## What runs today

These are separate experiments. There is no single image running all of Cadet.

| Experiment | What to follow |
|---|---|
| [Recovering a running clerk](LOADER.md#recovering-a-running-clerk) | Run `./native/outage.sh hvf` to power off a guest CPU and test a delayed reply. Follow the original grant into the replacement address space. |
| [Work stealing](LOADER.md#work-stealing) | Run `CADET_ACCEL=hvf ./spaces/repl.sh --fresh native/steal.fnl` and `./native/race.sh hvf`. Follow a queued clerk past a stalled scheduler and race two CPUs for one saved frame. |
| [One scheduler per CPU](LOADER.md#one-scheduler-per-cpu) | Run `CADET_ACCEL=hvf ./spaces/repl.sh --fresh native/percpu.fnl`. Measure decisions and clerk starts on three CPUs during a fourth scheduler's missed deadline. |
| [Replacing the scheduler](LOADER.md#who-pays-for-the-scheduler) | Run `CADET_ACCEL=hvf ./spaces/repl.sh --fresh native/policy.fnl`. Match the scheduler that issued each turn to its own sponsor bill. |
| [Time slicing and migration](LOADER.md#eight-clerks-on-four-cpus) | Run `CADET_ACCEL=hvf ./spaces/repl.sh --fresh native/eight.fnl`. Compare the EL0 scheduler's turn history with the sponsor ledger. See the [TLA+ and Lean results](VERIFICATION.md#time-slicing-and-migration). |
| [Native clerk recovery](storage/NATIVE.md) | Run `./storage/build.sh` and `./storage/check-native.sh hvf`. Stage the bound ELF and fork inputs in SQLite. Restart after settlement, then use `cadet.recover` to import the paid answer once. |
| [Native actors](LOADER.md) | Run `./native/build.sh` and `./native/check.sh hvf`. The four-CPU guest loads independently linked ELF actors from forkable program Spaces. [Run two clerks concurrently](LOADER.md#run-two-clerks-concurrently) and collect their results in either order. [Revoke a running supervisor](LOADER.md#revoke-a-running-supervisor) to test separate EL0 address spaces and a final Keel authorization check. The storage worker settles persistent credit after disconnect. Run `./native/detach.sh hvf` to test cold collection. Changing the selected executable can block a stale merge. |
| [SQLite storage server](storage/README.md) | Deposit CPU credit, install a Space revision and run it on a four-CPU guest. Crash the server before or after publication. Reboot to recover the answer and verify the persistent sponsor balance. |
| [Live guest from Fennel](formula/LIVE.md) | Submit a calculation against a named fork, keep editing while the four-CPU guest runs, then collect a version-checked result. Publication to the parent is a separate decision. |
| [Why work in a Space?](spaces/SPACES.md) | Run `./spaces/repl.sh --fresh`. Bind a fork, merge a quote and fund a stored Fennel formula. The hosted meter charges Lua instructions to an explicit session grant for one formula in one Space. |
| [Guest formula](formula/README.md) | Export the stored price function into a four-CPU image. The writer continues while Keel parks the Lua worker at zero credit. Refuel it, then check the rate version before publication. |
| [Fennel REPL](spaces/REPL.md) | Run `./spaces/repl.sh --demo` on the Mac without a guest. Inspect storage with `(cadet.where)` and dependencies with `(cadet.reads :trial :total)`. A changed parent input blocks the computed result even after compaction. |
| [IPC](ipc/README.md) and [capabilities](caps/README.md) | A caller lends CPU time to a server. Follow reply and cancellation through the [nested case](nested/README.md). |
| [External supervision](relief/README.md) | Four CPUs, two sponsors racing to fund one replacement supervisor, one winner charged. |
| [Hosted Space](spaces/README.md) | Four-CPU guests stream recovery events to a serial bridge. The hosted Lua Space uses macOS TCP and rebuilds its log index after a crash. Independent observer processes resume from saved cursors. |
| [Native networking](net/STACK.md) | Each guest runs four EL0 actors on 4–36 virtual CPUs. [Connect two guests](net/PAIR.md) over UDP. Interrupts and messages wake parked actors. The [interface owner pays for classification](net/STACK.md#who-pays-for-an-unsolicited-packet) and each application pays for its own execution. Guest TCP remains future work. |
| [Packet loans](net/README.md) | The earlier single-CPU driver lends a buffer to the IP actor for ARP and ICMP, then takes the same page back for transmission. |

## Earlier network and recovery checks

The central distinction is that **running the driver and returning its packet are separate decisions**. A voluntary pause lets the driver poll the rings. Only `DONE` hands the packet back. The new `yield` test checks that distinction against `echo` with the same traffic. Each extra round trip costs two actor switches and leaves the number of mapping changes unchanged.

From this directory, use the tool cache described in [the build notes](README.md#reproduce-on-apple-silicon).

```sh
./net/build.sh
./net/check.sh tcg 12 traffic
./net/check.sh hvf 12 traffic
./net/prove.sh
./relief/build.sh
./spaces/check.sh tcg
./spaces/check.sh hvf
./spaces/check.sh compact tcg
./spaces/check.sh compact hvf
./spaces/repl.sh --check
```

The Space check needs the prior [recovery fixtures](relief/README.md#reproduce) and Lua build. On this machine all 48 traffic boots passed, as did the hosted Space check and 64 SPARK checks. The [verification report](VERIFICATION.md) explains the limits of the proofs. The separate HVF timing issue from the previous session remains open. The traffic runs do not settle it.

## Live Space recovery and compaction

The [live test](spaces/live.lua) passed six runs on each accelerator, including a separate cold reopen of each [journal](spaces/journal.c). In each run, two guest boots produced six facts. The supervisor killed the Space worker after syncing event 3 and before replying. Its replacement reconstructed the ID index and returned `seen 3` on retry. A resumed from 2. B returned from 1 for events 2 through 5 and followed 6 alongside A. Every live report agreed with the guest's final accounting.

The [compaction experiment](spaces/COMPACTION.md) passed six runs on each accelerator. A published during incremental copying. B resumed from snapshot 8, applied 9 through 13 and merged one of five offline edits. A stale edit could neither recreate a deleted record nor overwrite a new incarnation. After another compaction, two replicas and a cold reopen agreed at 17. The journal retains immutable facts and current state, with an eight-event tail. Historical changes before the snapshot require separate retention if readers need every transition.
