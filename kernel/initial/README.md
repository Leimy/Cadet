# Boot one actor

The board starts one ordinary, preemptible actor. That actor can reserve resources for a child, decide who may run it, then collect its result. **Permission to run a worker gives the scheduler no access to the worker's private memory, result or unspent credit.**

The [live Cadet desktop](../../display/README.md) boots this same kernel. Its only boot program is [Start](../../display/initial/start.adb). Standalone examples substitute other first programs. The [network, disk and SQL guests](../README.md) still use their original resident services.

## Try it

From `keel-spark`, after [toolchain setup](../../README.md#reproduce-on-apple-silicon), build once. Subsequent runs require Python, QEMU and the build products. Use `tcg` in place of `hvf` for emulation.

```sh
./native/build.sh --initial
python3 native/initial/run.py hvf --schedule
python3 native/initial/run.py hvf --parallel --cpus 10
```

For a disposable Drawterm desktop, use

```sh
./display/live-build.sh
./display/terminal.sh --live --fresh --cpus 10
```

Omit `--fresh` to reopen your usual collection. Omit `--cpus` for the four-CPU default. In the Fennel prompt, run `(c.display)` twice. Check the CPU count, advancing frame numbers and separate balances. `(c.show :station)` reads the directory inside the guest.

## One actor on multiple CPUs

1. [Entry](entry.S) starts the other CPUs via PSCI. Each initializes its interrupt controller, timer and private trap stack. CPU 0 waits until they have all joined. Only one address space has an actor ready to run. Other CPUs wait for interrupts.
2. [Machine.Boot](machine.adb) gives the first actor the board's rights, spare contexts and CPU grant. The actor enters user mode on CPU 0. The desktop board additionally gives it staging memory, sixteen shareable data pages and authority to install images, wire channels and issue grants. Ordinary children start without that authority.
3. [Start](../../display/initial/start.adb) creates one scheduler per online CPU and a serial actor. They share read-only code, with separate page tables, writable memory, stacks, registers and time accounts. Init maps a queue page into the scheduler group and a different exchange page into the serial actor. It gives the CPU 0 scheduler the image and grant endowment and ownership of the other services.
4. Init starts the secondary schedulers with `Send` and calls `Run` on the CPU 0 scheduler. **Init is now waiting.** It spends no credit on the desktop loop. It can regain control if the CPU 0 scheduler exhausts its own allowance, ends a turn, exits or faults. It keeps its original board authority, including console access.
5. The [CPU 0 scheduler](../../display/initial/desktop.adb) runs the [serial actor](../../display/initial/services.adb) to exchange bytes with the Mac. Only that child receives a console grant. CPU 0 interprets the protocol and [checks each ELF](../../display/initial/images.adb). Keel seals the staged code and creates an unfunded child. CPU 0 connects its pages and notifications, issues credit and delegates a run right to one scheduler at a time.
6. Each [secondary scheduler](../../display/initial/services.adb) scans four queue entries in round-robin order. It runs a selected child for up to 2 ms, acknowledges the turn and signals CPU 0. A scheduler has no mapping of its workers' private memory. The schedulers trust one another with the queue page. CPU 0 still chooses placement and waits for a group to finish before reading results or changing mappings. The Mac runs Fennel, the compiler, the sponsor ledger and the Drawterm adapter.

### What happens when serial runs out?

The serial actor has **4 ms of execution every 16 ms** by default. Each scheduler has its own **4 ms every 10 ms**. These are separate ceilings issued under board authority. They do not reserve guaranteed CPU time or draw on the compositor's `:desktop` account. The initial actor uses the board settings for its own startup and gives the driver an independent window with the same parameters.

When the driver reaches zero, Keel saves its frame and returns `No_Time` with the next eligible counter value to the CPU 0 scheduler. An early retry returns that deadline again. The desktop waits on one alarm, then resumes the same transfer. The next window supplies one allowance even if many windows elapsed. **No REPL refuel is required.** With no work, the driver waits for a FIFO interrupt and schedulers sleep until a wake interrupt. No periodic accounting tick runs.

Already assigned work can proceed on other CPUs. The live desktop still relies on serial for new input and pictures, so a stalled link can visibly pause it. The [test coordinator](../../display/initial/exercise.adb) uses the same kernel, bootstrap, driver and local schedulers to run a worker during a forced cutoff. It is linked only in the test image.

For a live placement sample use `(c.display :simulation)`. The `:last-cpu` field is the CPU of that actor's most recent completed turn at the last frame update. It can be absent before the first sample. An actor can move between turns. Sampling two different CPUs establishes placement, while measuring overlapping execution requires timing.

The [parallel test](../../native/initial/parallel.adb) creates three children. Each reports its CPU and the counter at the beginning of a 10 ms turn. The first and last starts must be less than 10 ms apart. It separately tries an occupied actor on a free CPU and a ready actor on an occupied CPU, reuses a slot and runs a fourth child to exhaustion.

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

[Machine.Boot and Machine.Trap](machine.adb) use the same context type for every actor. **The owner controls the resources, the caller gets control back and the running actor pays.** The caller and creator can be different. The kernel stores those relationships, registers, a translation root and credit. It has no scheduler role, worker role, run queue policy, ELF parser or sponsor database.

| User operation | Kernel action |
|---|---|
| `Create` · `svc #1` | Check construction authority, permitted image, rights subset, spare capacity and ticks. Reserve resources and return a fresh identity without executing the child. |
| Finish · `svc #2` | Save the result, freeze the remaining balance and return a disposition to the waiting caller. |
| `Delegate` · `svc #3` | Only the owner may designate another of its ready or running children to run a ready target. Zero removes that permission. The owner retains its own right. No page mapping changes. |
| `Run` · `svc #4` | Require the owner or designated caller and a ready target. Switch address spaces and arm the timer for the smaller of the requested turn and remaining credit. |
| `Collect` · `svc #5` | The owner collects the terminal result, remaining ticks and capacity of an ordinary subtree once. Periodic service grants cannot be cashed out this way. |
| `Yield` · `svc #6` | Preserve the frame and return control to the caller. A timer cutoff also preserves the frame while credit remains. |
| `Send` · `#7` | From CPU 0, start an authorized ready child on a free secondary CPU. Ordinary turns have a finite limit. A periodic child stays assigned across its windows and requires a limit covering its full allowance. |
| Install, map, link · `#8–10` | Check the caller's endowment. Seal an image, map an owned data page into an empty leaf before first execution, or bind a signal port to a live identity. |
| Issue, inspect, retire · `#11–13` | Give a drained child credit, inspect its disposition or recover the residual balance and slot after stopping. |
| Park · `#14` | A periodic actor can wait on a local interrupt or an absolute timer deadline. An early notification stays pending across budget cutoffs. The caller rechecks its queue or device on return. |
| Wait and signal · `#15–16` | Consume a pending notification or sleep. Signal only a linked identity. A retired identity cannot wake its replacement. |
| Notify · `#17` | The endowed owner can wake a child after publishing input. |
| Provision · `#18` | Endowed init sets a periodic allowance on an unstarted child. It may endow one constructor and place subsequent services under that constructor while retaining a run right. |

[User stubs](../../native/initial/ports.S) pass registers only. On entry `x0–x4` carry an application word, rights, spare capacity, ticks and timer frequency. The online CPU count is in `x5` and init receives the period in ticks in `x6`. Creation takes a constructor selector, rights, spare count, ticks, argument and image number in `x0–x5`. The [receipt](../../native/initial/actors.ads) in `x0–x3` holds status, value, the caller's balance and a refund. `Run` normally zeros the value and refund. On a periodic cutoff the value holds the deadline. A fault or timeout is reported without exposing the stopped registers.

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

The [board grant](../../display/initial/pack.py) at `0x400a0000` has six 64-bit words for rights, spare contexts, milliseconds, extra boot images, the optional endowment and the period in milliseconds. The last two default to zero for the one-shot examples. [Entry](entry.S) and [Regions](regions.adb) establish the first mapping. Each new context has 32 KiB of private data initialized from its image and a cleared 16 KiB stack. The selected code is read-only. Only a console grant maps the UART.

This profile supports 48 live contexts, up to three boot-supplied images and one designated runner per target. Construction covers any supplied boot image. The desktop has three client channels. At 36 CPUs the full desktop uses 42 contexts including init, the serial actor, schedulers, compositor and three clients. A single lock serializes kernel state transitions, including page-table construction and image copying. The lock is released before any interrupt wait or return to user mode. Revocation takes effect between turns. An owner waiting for its scheduler must regain control first. The timer charges from dispatch through trap entry. Kernel work between those intervals is outside the grants. When the initial actor stops, the board powers off.

```sh
./kernel/initial/prove.sh
./kernel/initial/check-rejection.sh
./display/live-build.sh
python3 display/check-initial.py
python3 native/initial/run.py tcg --check
python3 native/initial/run.py hvf --check
python3 native/initial/run.py tcg --parallel --cpus 36
```

The [build guard](check-link.py) checks the full privileged link map and the language and source recorded for each compilation unit before producing the boot image. The only inputs are Machine, Grants and Regions in SPARK, plus AArch64 entry and memory routines. `Convention => C` specifies a calling convention. The [negative test](check-rejection.sh) tries an additional C object and a C object under an allowed filename. The [desktop test](../../display/check-initial.py) compares the kernel bytes, checks tickless idle and placement on 4 and 36 TCG CPUs and forces replenishment with a 1 ms allowance every 20 ms. See the [renewal evidence](../../VERIFICATION.md#independent-service-budgets).

GNATprove checks the [transfer and delegation contracts](grants.ads), disjoint backing ranges, page descriptors, initialization and runtime checks. The [audit ELF](../../native/initial/audit.adb) also tests refusal, subtree reclamation and root preemption. The emulated test checks exception traces for the specific data and stack addresses used by the [isolation tests](../../native/initial/isolation.S). The trusted boot inputs, assembly, register transfers, linker addresses and hardware remain outside the proof. These checks do not establish end-to-end isolation or multicore correctness.
