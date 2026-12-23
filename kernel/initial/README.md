# Boot one actor

The board starts one ordinary, preemptible actor. That actor can reserve resources for a child, decide who may run it, then collect its result. **Permission to run a worker gives the scheduler no access to the worker's private memory, result or unspent credit.**

This opt-in SPARK profile shares Keel's AArch64 trap frame, GIC setup, exception vectors, page definitions and native ELF layout. The existing Cadet REPL, network, SQL and display guests still use [resident dispatchers and an issuer](../README.md).

## Try it

From `keel-spark`, after [toolchain setup](../../README.md#reproduce-on-apple-silicon), build once. Subsequent runs require Python, QEMU and the build products. Use `tcg` in place of `hvf` for emulation.

```sh
./native/build.sh --initial
python3 native/initial/run.py hvf --schedule
```

## Who can run the worker?

[The launcher](../../native/initial/run.py) supplies three trusted, separately linked AArch64 ELFs. All three use the same virtual entry address. Only [the initial actor](../../native/initial/director.adb) starts at boot. The names and responsibilities below are entirely in user space.

| Actor | What it receives in the default 100 ms example |
|---|---|
| Initial actor | Construction, console, two spare contexts and the original 100 ms. It keeps roughly 55 ms after the two reservations. |
| [Worker](../../native/initial/worker.adb) | 25 ms, one input word, private data and stack |
| [Scheduler](../../native/initial/policy.adb) | 20 ms, a worker identifier and permission to run that worker only when the owner grants it |

The owner calls `Create` twice. Both children are suspended. The owner knows both identities. An identity selects an actor within this boot. Keel also checks who is making the request.

1. The owner runs the scheduler. It already knows the worker's identity. Its first attempt to run the worker returns `Denied`. It yields to the owner.
2. The owner calls `Delegate (Work, Scheduler, R)`. The scheduler can now call `Run (Work, Limit, R)`. It cannot collect the answer, delegate the right to a third party or create actors. The scheduler's own timer stops while the worker executes.
3. The worker computes 6 × 7, saves 42 in private memory and yields. Its registers and address space remain available for its next turn. The scheduler receives `Paused` and yields in turn.
4. The owner calls `Delegate (Work, 0, R)`. The scheduler's next attempt returns `Denied`. After a fresh grant, the scheduler resumes the worker, which returns its saved answer.
5. The scheduler sees completion. The owner calls `Collect` on each child. Only the owner's receipt contains the worker's 42 and the refund. Collecting a second time fails.

The next tests give a scheduler a live run right and try a direct read of the worker's physical data backing and a write to its stack backing. Two separate scheduler instances fault. The owner can still resume the worker and recover 42. A recycled slot has a new identity, so the replacement needs a fresh grant. A final worker spins forever. The scheduler chooses a 1 ms first turn. Keel preempts the worker, then stops its next turn when the worker exhausts its own grant.

## What Keel knows

[Machine.Boot and Machine.Trap](machine.adb) use the same context type for every actor. **The creator owns the resources, the caller gets control back and the running actor pays.** The caller and creator can be different. The kernel stores those relationships, registers, a translation root and credit. It has no scheduler role, worker role, run queue policy, ELF parser or sponsor database.

| User operation | Kernel action |
|---|---|
| `Create` · `svc #1` | Check construction authority, permitted image, rights subset, spare capacity and ticks. Reserve resources and return a fresh identity without executing the child. |
| Finish · `svc #2` | Save the result, freeze the remaining balance and return a disposition to the waiting caller. |
| `Delegate` · `svc #3` | Only the owner may assign a ready sibling to run its ready child. Zero removes that permission. The owner retains its own right. No page mapping changes. |
| `Run` · `svc #4` | Require the owner or designated caller and a ready target. Switch address spaces and arm the timer for the smaller of the requested turn and remaining credit. |
| `Collect` · `svc #5` | The owner alone receives the terminal result and reclaims unused ticks and context capacity once. Any uncollected descendants are retired with that child. |
| `Yield` · `svc #6` | Preserve the frame and return control to the caller. A timer cutoff also preserves the frame while credit remains. |

[User stubs](../../native/initial/ports.S) pass registers only. On entry `x0–x4` carry an application word, rights, spare capacity, ticks and timer frequency. Creation takes a constructor selector, rights, spare count, ticks, argument and image number in `x0–x5`. The [receipt](../../native/initial/actors.ads) in `x0–x3` holds status, value, the caller's balance and a refund. `Run` zeros the value and refund. A fault or timeout is reported without exposing the stopped registers.

## Recursive creation

```sh
python3 native/initial/run.py hvf
python3 native/initial/run.py hvf --no-create
python3 native/initial/run.py hvf --spare 7 --ms 250
```

[Chain](../../native/initial/chain.adb) uses [Launch](../../native/initial/actors.adb), a user-mode helper that creates, runs and collects a child using the original ELF. In the default run on a 24 MHz guest the first messages are

```text
enter depth=0 rights=3 free=2 ticks=2400000
enter depth=1 rights=3 free=1 ticks=2100000
enter depth=2 rights=3 free=0 ticks=1837500
```

Each row draws from the previous row's grant. `rights=3` combines construction (1) and console access (2). `free=2` means capacity for two more contexts. `--no-create` keeps that capacity but removes the constructor right. Even the first actor receives `Denied`. The last command allows eight instances without rebuilding the kernel.

## Boundaries and evidence

The board supplies four words at `0x400a0000` for rights, spare contexts, milliseconds and number of extra ELF images. [Entry](entry.S) and [Regions](regions.adb) establish the first mapping. Each new context has 32 KiB of private data initialized from its image and a cleared 16 KiB stack. The selected code is read-only. Only a console grant maps the UART.

This profile supports eight live contexts, up to three boot-supplied images and one designated runner per target. Construction covers any supplied image. One CPU executes synchronous turns while the other CPUs stay powered off. Revocation takes effect between turns. An owner waiting for its scheduler must regain control first. The timer charges from dispatch through trap entry. Kernel work between those intervals is outside the grants. When the initial actor stops, the board powers off.

```sh
./kernel/initial/prove.sh
python3 native/initial/run.py tcg --check
python3 native/initial/run.py hvf --check
```

GNATprove checks the [transfer and delegation contracts](grants.ads), disjoint backing ranges, page descriptors, initialization and runtime checks. The [audit ELF](../../native/initial/audit.adb) also tests refusal, subtree reclamation and root preemption. The emulated test checks exception traces for the specific data and stack addresses used by the [isolation tests](../../native/initial/isolation.S). The trusted boot inputs, assembly, register transfers, linker addresses and hardware remain outside the proof. These checks do not establish end-to-end isolation or multicore correctness.
