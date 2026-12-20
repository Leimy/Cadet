# Keel kernel source

**Start with [handle in dispatch.c](dispatch.c).** It receives an exception frame, CPU number, timestamp and interrupt flag. It returns the next frame and translation root to resume. [entry.S](entry.S) is the AArch64 side of that interface.

This directory is the starting point for the four-CPU native image used by `(cadet.connect :hvf :native)`. The [original SPARK model](../src/keel.adb) and the other bootable experiments have their own entry points. The native build links only the units listed in [native/build.sh](../native/build.sh).

## What belongs in Keel?

**Keep application policy in user space.** Keel protects memory, transfers bounded messages, enforces CPU grants and arbitrates withdrawal. A change in CPU placement, Space naming, storage, pricing or supervisor policy should require no kernel change. In review, ask what authority the hardware or kernel must enforce. Put the rest in an actor.

| Privileged mechanism | Source |
|---|---|
| Bring up four CPUs and save exception state | [entry.S](entry.S), [register saves](../pairs.inc), [vectors](../vectors.inc), [GIC](../nested/gic.inc) |
| Construct translation tables and switch address spaces | [page descriptors](../mmu/pages.adb), [per-domain mappings](../mux/mapping.adb), [MMU enable](../mux/enable.S), [native page layout](native-pages.c) |
| Check endpoint operations, deliver register messages and arm the timer | [dispatch.c](dispatch.c), [IPC selectors](ipc.h) |
| Set up a fresh user frame and instruction cache | [launch.inc](launch.inc) |
| Charge elapsed ticks and return unused credit | [SPARK credit book](../budget/credit.adb), [Ada adapter](fuel.adb) |
| Arbitrate a single-use conditional operation against withdrawal | [delegation.inc](delegation.inc) |

## Who picks a CPU?

**[The EL0 scheduler](../native/scheduler.c) picks the CPU.** CPU 0 boots the machine and starts its peers. Each of the four CPUs enters the same loop with its own saved frame, stack and local timer. Each can run a loaded program, a loader or the serial endpoint. No CPU number confers authority over a service. Keel identifies a caller by the exception frame it owns.

The transport and schedulers share [two user pages](../native/schedule.h) for their placement decisions and slice histories. The transport sets the first preferred CPU. Each scheduler thread scans its local candidates in circular order. For a group it requests 10 ms turns and directs each interrupted clerk to the next CPU. Between turns it offers to load an image or drive the serial port. The CPU choice and quantum are EL0 decisions. Keel limits the requested interval to the remaining credit.

| Actor or service | Address space ID | User mappings |
|---|---|---|
| [Serial transport](../native/transport.c) | 1 | Device page, writable staging area, shared scheduling pages, private stack |
| [Scheduler threads](../native/scheduler.c) | 2 | Four stacks and shared scheduling pages |
| [ELF loaders](../native/loader.c) | Odd IDs 3 through 17 | Shared read-only staging area and separate writable, non-executable destinations |
| [Loaded programs](../native/actor.h) | Even IDs 4 through 18 | Identical virtual layout backed by separate code, data and stack pages |

The built-in services share read-only code. Neither loaded program has access to that code or the device. The boot-time [mapping check](native-pages.c) inspects the actual page descriptors.

### Follow a migrating clerk

1. [The REPL](../spaces/guest.lua) pins each launch's bindings and versions. [The SQLite worker](../storage/live.inc) reserves each sponsor's grant and sends a unique attempt ID. It can settle receipts in any order.
2. The transport decodes the serial frame, converts the grant to ticks and posts an input message. A group waits in EL0 until the host signals release. The host waits for an acknowledgement that the loader has finished before refilling the shared staging area. There is only one copy of the transport frame. It can yield on one CPU and resume on another.
3. An EL0 scheduler requests a loader via `K_LOAD`. Keel claims that context atomically. The loader interprets ELF and supplies an entry point via `K_READY`. Keel initializes the actor frame and makes the instructions visible across cores. A rejected image costs zero actor ticks.
4. `K_PEEK` returns the current readiness generation. `K_RUN` consumes it with an atomic compare-and-exchange. A failed claim leaves credit untouched. The first successful call opens the slot's [credit book](fuel.adb). Later calls reuse its balance. The CPU arms its own timer and enters the actor.
5. The actor reads numbered slots via `K_READ`. A timer interrupt saves its frame. Keel charges the elapsed interval, retaining the same ticket, ASID, stack, registers and read mask. If credit remains, it publishes a new generation only after that debit. With release/acquire ordering the next claimant sees the saved state. An old observation cannot start a second copy. There is no debit while waiting for another claim.
6. The EL0 caller logs the CPU and counter samples, then assigns the next turn. On reply, fault or exhaustion, Keel closes the book once. The transport waits for the final log entry before releasing the slot. It sends the kernel receipt and EL0 trace to the host.
7. The host [checks the intervals](../storage/live.inc) against the kernel's aggregate charge and records them with the attempt in one SQLite transaction. [Collection](../LOADER.md#eight-clerks-on-four-cpus) separately checks fork and program versions.

For a [supervisor](../native/router.c), the transport translates a name into a numbered choice. The final conditional operation competes atomically with withdrawal of its permit. Keel enforces the permitted range. The REPL checks namespace versions before changing a binding.

### Limits of the prototype

Four CPUs and eight execution contexts are provisioned at boot. The message layout and memory windows are fixed. Scheduler, transport and loaders are trusted, built-in EL0 services. Their polling and loading time falls outside the program grants. Ordinary `spawn` requests use one turn. `spawn-all` requests use time slices and can migrate within this guest. Supervisor control still needs the connection exclusively. Process recovery on another machine and recovery of a running frame after guest failure remain future work.

The standalone formula and storage test images still use [their own dispatcher](../formula/live.c) with privileged test transport. The link check below applies to the interactive native image only. See [verification scope](../VERIFICATION.md) for the individual SPARK and model-checking results. The C and assembly in this image have no whole-kernel proof.

## Check the boundary

From the repository root after [toolchain setup](../README.md#reproduce-on-apple-silicon), run

```sh
./native/build.sh
. ./env.sh
aarch64-elf-size -A build/native/guest.elf
sh kernel/check-layout.sh
CADET_ACCEL=hvf ./spaces/repl.sh --fresh native/eight.fnl
CADET_ACCEL=hvf ./spaces/repl.sh --fresh native/parallel.fnl
CADET_ACCEL=hvf ./spaces/repl.sh --fresh native/routes.fnl
```

The [linker script](../policy/map.ld) assigns privileged code to `.kernel` and the built-in user code to `.user`. [The build check](check-layout.sh) verifies input object placement and checks the live kernel's C dependencies. Inspect `build/native/guest.map` for individual symbols. Section sizes include padding and read-only data. Writable state, stacks, translation tables and separately loaded actors have separate footprints.

In a disposable build, reversing the next-CPU step in [scheduler.c](../native/scheduler.c) changed the first clerk's route from 1 → 2 → 3 → 0 to 1 → 0 → 3 → 2 on HVF. Extracting `.kernel` with `aarch64-elf-objcopy -O binary -j .kernel` gave identical privileged bytes in both builds. The `.user` bytes changed. Replacing this built-in scheduler still requires rebuilding and booting the guest. See the [migration model and Lean results](../VERIFICATION.md#time-slicing-and-migration) for the accounting assumptions.

[The native check](../native/check.sh) also runs a 190 ms clerk with a 3 ms grant on each CPU. It checks the elapsed guest interval as well as the charge. A late voluntary reply with the charge capped at 3 ms would fail the elapsed-time check.
