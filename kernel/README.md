# Keel kernel source

**For the live desktop, `:network` and standalone examples**, follow [the SPARK boot path](initial/README.md) through [Machine.Boot and Machine.Trap](initial/machine.adb). The owner can [delegate a run right](initial/README.md#who-can-run-the-worker) without sharing memory.

**For the mixed clerk/UDP, disk and SQL guests, start with [handle in dispatch.c](dispatch.c).** It receives an exception frame, CPU number, timestamp and interrupt flag. It returns the next frame and translation root to resume. [entry.S](entry.S) is the AArch64 side of that interface.

`(cadet.connect :hvf :native)` starts the clerk and network guest. The [original SPARK model](../src/keel.adb) and the other bootable experiments have their own entry points. The [native build](../native/build.sh) invokes the [shared image link step](../net/stack-build.sh).

## What belongs in Keel?

**Keep application policy in user space.** Keel protects memory, transfers bounded messages, enforces CPU grants and arbitrates withdrawal. A change in CPU placement, Space naming, storage, pricing or supervisor policy should require no kernel change. In review, ask what authority the hardware or kernel must enforce. Put the rest in an actor.

### Live desktop, network and standalone kernel

| Where to look | Responsibility |
|---|---|
| EL1 · [entry.S](initial/entry.S), [Machine](initial/machine.adb) | Bring up CPUs, enter and leave traps, check requests, save frames and arm deadlines. |
| EL1 · [Grants](initial/grants.ads), [Regions](initial/regions.ads) | Check time transfers, runner identities, page descriptors and memory ranges. |
| EL0 · [Start](../display/initial/start.adb), [Launch](../display/initial/launch.adb), [Desktop](../display/initial/desktop.adb) | Create the desktop services and admit client programs. |
| EL0 · [Services](../display/initial/services.adb), [Work_Queues](../display/initial/work_queues.ads), [atomic operations](../display/initial/ports.S) | Drive the UART and choose, claim or steal the next turn. |
| EL0 · [Apple board setup](../mac/board/network_start.adb), [SPARK vsock](../mac/board/vsock.adb) | Configure the two disks and console on Apple Virtualization.framework. The serial actor speaks vsock in place of the UART. |
| EL0 · [Network_Start](../net/initial/network_start.adb), [Network](../net/initial/network.adb) | Configure PCI and DMA, admit four network actors and turn device events into work. |

[Trace the boot sequence](initial/README.md#one-actor-on-multiple-cpus) or look up [a system call](initial/README.md#what-keel-knows). The [build guard](initial/check-link.sh) covers the privileged boot and runtime image.

### Clerk, network and storage kernel

The following source table and dispatcher walkthrough cover the original native profile.

| Privileged mechanism | Source |
|---|---|
| Bring up CPUs and save exception state | [entry.S](entry.S), [register saves](../pairs.inc), [vectors](../vectors.inc), [GIC](../nested/gic.inc) |
| Construct translation tables and switch address spaces | [page descriptors](../mmu/pages.adb), [per-domain mappings](../mux/mapping.adb), [MMU enable](../mux/enable.S), [native page layout](native-pages.c) |
| Check endpoint operations, deliver register messages and arm the timer | [dispatch.c](dispatch.c), [IPC selectors](ipc.h) |
| Set up a fresh user frame and instruction cache | [launch.inc](launch.inc) |
| Charge elapsed ticks and return unused credit | [SPARK credit book](../budget/credit.adb), [Ada adapter](fuel.adb) |
| Arbitrate a single-use conditional operation against withdrawal | [delegation.inc](delegation.inc) |

## Where is the disk driver?

[The storage profile](../disk/README.md) uses the PCI and SMMU setup in [board code](../net/platform.c). The [block queue](../disk/virtblk.adb), [on-disk commits](../disk/journal.adb), [access policy](../disk/programs.ads) and [editor](../disk/editor.adb) all run in user mode. The build requires the same runtime kernel bytes as the mixed clerk/UDP profile. Keel sees page rights, interrupts, notifications and CPU grants.

## Where is the display driver?

The [live display](../display/README.md#run-a-clock-and-a-simulation) boots [one SPARK actor](../net/initial/network_start.adb). It creates a [serial driver and local schedulers](../display/initial/services.adb) and waits. The [CPU 0 scheduler](../display/initial/desktop.adb) admits programs and posts input. The [worker schedulers](initial/README.md#can-work-continue-without-cpu-0) claim and steal turns in EL0. [Keel](initial/machine.adb) enforces those choices with generic memory, execution and notification operations. The [link guard](initial/check-link.sh) covers boot and runtime together. See [the desktop boot sequence](initial/README.md#one-actor-on-multiple-cpus) for the independent board grant and the limits of the current implementation.

The [Apple Virtualization drawing board](../display/README.md) uses the single-CPU [trap entry](../ipc/entry.S), [SPARK rendezvous](../ipc/rendezvous.adb) and [split roots](../mmu/pages.adb). Its [boot extension](../display/board.adb) maps the painter and device service separately. [VirtIO](../display/virtio.adb) and [vsock and libdraw](../display/surface.adb) execute at EL0. The [link check](../display/build.sh) rejects either unit in privileged code. No runtime display policy lives in Keel.

## Where is the network stack?

For both [Drawterm UDP](../display/README.md#send-udp-from-drawterm) and the headless `:network` session, follow the [board handoff](initial/README.md#how-does-a-device-reach-an-actor) from init to the NIC. The [SPARK coordinator](../net/initial/network.adb) connects the same four actor programs described below. Keel checks device ownership and latches the interrupt. The coordinator, driver and other actors handle the rest.

### How does the older mixed guest differ?

The [native REPL and network test peer](../net/STACK.md#use-the-repl-and-the-nic-together) boot the same image with [generic notifications](notify.inc). Before enabling the MMU, [board setup](../net/platform.c) configures PCI and the SMMU, grants one actor the registers and DMA pool, binds separate peripheral interrupts to the driver and the issuer, and maps one-way pages and matching signal selectors between neighbors. Boot code in `.board` includes the initial page builder. The [link and dependency check](check-layout.sh) separates the issuer extension from the kernel and board code.

The notification state is a single latch per actor. `K_WAIT` atomically parks only if the latch is empty. Keel debits the ending interval and saves the continuation as for a timer pause. Both token lookup and the final claim check the latch. `K_SIGNAL` can post to a preassigned neighbor, and the issuer can wake the device owner for shutdown. A post wakes a funded actor. It grants no CPU time. The issuer can read the remaining credit of a parked generation with `K_BALANCE` and count device interrupts with `K_INTERRUPTS`.

A `K_RENEWABLE` context starts with a saved frame and zero credit. On exhaustion Keel closes its credit book, keeps the frame and publishes `DRAINED` without a ready token. An interrupt preserves the interrupted PC. If a supervisor call traps at or past the cutoff, the handler has applied none of its effects and backs the PC up one instruction to retry that call. A signal completed before the cutoff stays completed. Notifications can still accumulate in the latch while the frame is frozen.

Only the issuer can renew a drained frame with a positive tick allowance via `K_RENEW`. This publishes a fresh token. The next successful claim opens a fresh credit epoch. `K_BALANCE` reports `K_EMPTY` while drained, zero for an unavailable sample, or the remaining ticks for a parked generation. The issuer uses `K_RETIRE` to withdraw a frame and collect a final receipt even when no credit remains. One-shot clerks keep their terminal timeout behavior.

The [user-space launcher](../net/launch.c) selects this mechanism for interactive network actors. The [host worker](../storage/network.inc) chooses the payer specified by the REPL, validates grant IDs and commits the reservation before sending any ticks. Keel sees only slots, frames and ticks.

Only a dispatcher can call `K_IDLE`. Zero checks pending interrupts without waiting. A positive tick count requests a timeout. `K_INDEFINITE` disables the local timer before `WFI`. The dispatcher normally chooses this last option when its queue is empty. Every actor launch still arms the higher-priority preemption timer against its remaining grant.

Keel admits external interrupts between turns, masks and acknowledges the asserted line, and publishes a count. For an actor line it also posts to the bound actor. For the issuer line the dispatcher visits the issuer when it returns to its loop. Each owner can rearm only its own line with `K_REARM`. Interrupt numbers live in [board setup](../net/platform.c). The [PL011 code](../native/serial.h) runs in the issuer's user address space.

When `K_IDLE` reports an issuer interrupt, EL0 visits the issuer before launching a new turn. A serial frame can otherwise cost one full turn per byte. For conditional calls, the dispatcher can pass a one-based CPU number to `K_LOAD` to notify when the actor publishes its in-flight event. This lets a supervisor keep running while the issuer acknowledges its start and accepts a withdrawal. The scheduling choices stay in EL0.

The issuer returns one opaque word through `K_YIELD` to the dispatcher that called `K_PUMP`. The [EL0 dispatcher](../native/scheduler.c) interprets load and release requests, publishes initial routes and coalesces concurrent visits to the issuer. A visit racing a yield forces another check or takes ownership after release. This lets a pending receipt make progress without a periodic wakeup. See [the quiet guest](../net/STACK.md#what-wakes-a-quiet-guest).

The [EL0 launcher](../net/launch.c) loads [VirtIO](../net/nic.c), [IPv4](../net/ipv4.c), [UDP](../net/udp.c) and [the application](../net/service.c) as four independent ELF files. They handle queues, packets and port selection in user space. No network system calls were added.

The [two-guest test](../net/PAIR.md) uses the same image and a second set of client ELFs. The issuer publishes an application request in the driver's existing control page and signals the device owner. The driver publishes completed replies on its status page. UDP, IPv4, delivery checks and resuming the remote application after a deposit require no new kernel operation.

## Who replenishes dispatch credit?

On the [desktop](initial/README.md#what-happens-when-serial-runs-out) and `:network`, each scheduler has an independent allowance. Keel enforces the window and checks the next eligible time before a service can resume. The following shared dispatch budget applies to the **clerk and network guest**.

The [resident dispatcher](../native/scheduler.c) and issuer share [EL0 accounting code](../native/allowance.c) in a read-only `.runtime` page. Their writable state contains the boot's service and recovery counters. A CPU without dispatch credit releases its offers before asking for a timed `K_IDLE` if work is ready. A refill uses `K_ROUTE` to recheck ready queues. [The policy](../BUDGETS.md#how-does-the-machine-refuel-itself) defines periods and prices. No new system call, kernel budget type or periodic timer is involved.

## How does one CPU wake another?

In the notification-enabled image the EL0 dispatcher publishes its next queue under the plan lock. Only a dispatcher can call `K_ROUTE`. The arguments name the actor slot and the CPU whose queue should be checked. Keel stores that CPU in the actor's parked latch. If a signal arrived first, the latch is already posted and Keel requests a check immediately. If it arrives later, the signal finds the selected CPU in the latch. An actor can only signal a boot-bound neighbor.

A [per-CPU flag](notify.inc) closes the gap between an empty queue scan and `WFI`. A post changes the flag to rescan. If the CPU has already committed to wait, the first such post also raises GIC SGI 1 on that CPU. Further posts coalesce until the next scan. The [entry code](entry.S) enables the interrupt on each redistributor at a priority masked during actor execution. `K_IDLE` acknowledges it between turns. The issuer can read each CPU's received count via `K_INTERRUPTS`.

An interrupt carries no dispatch token. Even a delayed interrupt only causes the scheduler to scan again. The existing readiness claim and grant checks still govern execution. See [the model](../VERIFICATION.md#interprocessor-wakeups) and [measurements](../net/STACK.md#measure-a-remote-wakeup).

## How many CPUs can boot?

The desktop and both network guests support [4 through 36 CPUs](../README.md#choose-a-cpu-count). For the desktop and `:network` see [the SPARK boot path](initial/README.md#one-actor-on-multiple-cpus). The clerk and network guest uses one image for [all supported counts](smp.h). The [host](../storage/link.inc) sets QEMU's `-smp`. The [boot loop](entry.S) asks PSCI to start each secondary until QEMU reports an absent target or the image reaches its capacity. This assumes contiguous QEMU virt GICv3 CPU groups of 16. CPU 35 is group 2, member 3. PSCI receives affinity `0x203` and an independent linear context ID of 35. The secondary keeps that ID in `TPIDR_EL1` for stack selection, redistributor setup and trap handling. Wake SGIs use the group plus a one-bit target list.

CPU 0 checks the [online mask](dispatch.c) after the secondary redistributors and timers are initialized. It publishes the count and starts the issuer with that value. The worker rejects a mismatched hello before admitting work. Each collective idle measurement checks that many waits. The [Lean model](../net/model/Affinity.lean) checks the target encoding. [The live test](../native/smp.fnl) exercises the final CPU and a wrap back to CPU 0.

[The page builder](native-pages.c) maps a common privileged, non-executable block at `0x40600000`. It holds the saved dispatcher frames and separate EL1 stacks. Only the dispatcher root has a user-writable mapping of its stack backing, at virtual address `0x40150000`. The boot code reserves capacity for the maximum size. No memory allocation or CPU hotplug happens during dispatch.

## Who picks a CPU?

On the desktop and `:network`, [worker schedulers](initial/README.md#can-work-continue-without-cpu-0) claim queued turns on their own CPUs. CPU 0 handles external requests and snapshots.

**In the clerk and network guest, [EL0 code](../native/scheduler.c) picks the CPU.** CPU 0 boots the machine and starts its peers. Each online CPU enters the same loop with its own saved frame, stack and local timer. Each can run a loaded program, a loader or the serial endpoint. No CPU number confers authority over a service. Keel identifies a caller by the exception frame it owns.

The transport and dispatcher share [39 user pages](../native/schedule.h) for placement, service selection and slice histories. The transport picks the first preferred CPU. The resident dispatcher checks the four network queues ahead of the eight clerk queues. It uses disjoint candidate masks and bypasses the clerk scheduler’s locks for network work. Its default 10 ms turns keep ordinary clerks on the chosen CPU and rotate grouped clerks. A [separately loaded policy](../native/choose.c) can choose an eligible candidate, migration target and turn length. Keel limits the requested interval to available credit.

| Actor or service | Address space ID | User mappings |
|---|---|---|
| [Serial transport](../native/transport.c) | 1 | Device page, writable staging area, shared scheduling pages, private stack |
| [Scheduler threads](../native/scheduler.c) | 2 | One stack per CPU and shared scheduling pages |
| [ELF loaders](../native/loader.c) | Odd IDs 3 through 47 | Shared read-only staging area and separate writable, non-executable destinations |
| [Clerks or supervisor](../native/actor.h) | Even IDs 4 through 18 | Identical virtual layout backed by separate code, data and stack pages |
| [Network actors](../net/STACK.md) | Even IDs 20 through 26 | The driver has the NIC and DMA pool. Each neighbor pair has directional message pages |
| Checkpoint continuations | 49 through 56 | Same immutable instructions, separate writable data and stack. Only the slot's own loader can write both banks |
| [Replaceable policy](../native/choose.c), standby and candidate | Even IDs 28 through 48 | Same private ELF layout, no shared scheduling pages |

The two resident services share read-only code. The issuer alone maps the additional read-only bootstrap and status code in `.issuer`. The [linker](../policy/map.ld) places the dispatcher on its own EL0 text page. In the loaded roots the same virtual address maps to private image backing. No loaded program has access to the resident code or the serial device. The boot-time [mapping check](native-pages.c) inspects the actual page descriptors.

### Follow a migrating clerk

1. [The REPL](../spaces/guest.lua) pins each launch's bindings and versions. [The SQLite worker](../storage/live.inc) reserves each sponsor's grant and sends a unique attempt ID. It can settle receipts in any order.
2. The transport decodes the serial frame, converts the grant to ticks and posts an input message. A group waits in EL0 until the host signals release. The host waits for an acknowledgement that the loader has finished before refilling the shared staging area. There is only one copy of the transport frame. It can yield on one CPU and resume on another.
3. An EL0 scheduler requests a loader via `K_LOAD`. Keel claims that context atomically. The loader interprets ELF and supplies an entry point via `K_READY`. Keel initializes the actor frame and makes the instructions visible across cores. A rejected image costs zero actor ticks.
4. `K_PEEK` returns the current readiness generation. `K_RUN` consumes it with an atomic compare-and-exchange. A failed claim leaves credit untouched. The first successful call opens the slot's [credit book](fuel.adb). Later calls reuse its balance. The CPU arms its own timer and enters the actor.
5. The actor reads numbered slots via `K_READ`. A timer interrupt saves its frame. Keel charges the elapsed interval, retaining the same ticket, ASID, stack, registers and read mask. If credit remains, it publishes a new generation only after that debit. With release/acquire ordering the next claimant sees the saved state. An old observation cannot start a second copy. There is no debit while waiting for another claim.
6. The EL0 caller logs the CPU and counter samples, then assigns the next turn. On reply, fault or exhaustion, Keel closes the book once. The transport waits for the final log entry and all outstanding proposals before releasing the slot. It sends the kernel receipt and EL0 trace to the host.
7. The host [checks the intervals](../storage/live.inc) against the kernel's aggregate charge and records them with the attempt in one SQLite transaction. [Collection](../LOADER.md#eight-clerks-across-cpus) separately checks fork and program versions.

### Revoking a running generation

[Recovery policy](../native/scheduler.c) stays at EL0. The dispatcher selects protected turns, sets the grace period, watches for overdue work and places the replacement. [The private loader](../native/loader.c) copies writable memory while the actor is stopped. The [mapping check](native-pages.c) checks both sets of pages against the loader aliases at boot.

* `K_RUN_SAVED` opens the same kind of grant as `K_RUN`. Before each primary turn, Keel enters the loader to copy the bank, saves the actor registers into the now idle loader frame and records the read mask. Only then can the turn become revocable.
* The running generation is an atomic token. A trap takes it before touching the grant, read set or reply. A nonterminal read restores it. `K_FENCE` can take the same token if the programmed end is older than the caller's cutoff. The first successful claim wins.
* A winning fence restores the saved reads and offers the saved frame in the other address space with a fresh generation. The credit book is still open with the balance from the last timer stop. The losing CPU's trap writes to its own original frame. Keel discards the operation, stops that local timer and returns `K_FENCED` to its dispatcher.
* `K_RELEASE` refuses reuse of either bank while the old execution could still write. The transport can deliver the winning receipt independently. An old dispatcher returning after reuse can update its own availability only.

[The live test](../LOADER.md#recovering-a-running-clerk) covers revocation of an uncommitted actor turn. A CPU lost inside an operation after Keel has claimed the token remains outside the fault model.

For a [supervisor](../native/router.c), the transport translates a name into a numbered choice. The final conditional operation competes atomically with withdrawal of its permit. Keel enforces the permitted range. The REPL checks namespace versions before changing a binding.

### How a policy becomes replaceable

**Keel provides a resumable endpoint.** The transport can post a service with an opaque ticket and a finite grant. A dispatcher claims its readiness generation with `K_CALL` and supplies two words plus a per-call tick limit in `x4`. The service reads them through `K_READ` and yields one word via `K_YIELD`. Keel debits that interval before offering the frame again. The next call resumes the same service with new inputs and its remaining budget. The timer covers the smaller of the call limit and the grant left. Keel checks the sampled elapsed time on synchronous exits too, so a late yield cannot win a race with a pending timer. A missed deadline closes the grant and returns unused ticks. Exhaustion takes precedence if the grant ran out. The raw last interval remains available separately from the capped debit. Only the transport can retire an idle service using `K_RETIRE` with the matching ticket.

**Cadet supplies the scheduling protocol.** The first input is a bit mask of local candidates, or a single aged remote slot if the CPU is idle and [stealing](../LOADER.md#work-stealing) is enabled. The second carries the CPU in the low byte, scan cursor in the next byte and CPU count starting at bit 16. Zero in that last field means four, preserving the original four-CPU input. Rebuild older policies that assume a two-bit CPU index before using them on larger guests. The answer packs a slot, the next CPU and a duration in milliseconds at bit offsets 0, 8 and 16. The [EL0 dispatcher](../native/scheduler.c) checks membership, CPU range and a 10–250 ms duration. The service has no clerk authority, serial page or access to the clerk's budget. An invalid answer, timeout or fault consumes the standby slot and promotes that service. The dispatcher retries the original mask and cursor with the same saved generations. If there is no standby or the retry fails, the resident policy decides. Keel knows only about the generic call limit. The [takeover rule](../LOADER.md#give-each-decision-a-deadline) lives in EL0.

**Only Keel claims the frame.** A short per-slot lock in [the dispatcher](../native/scheduler.c) protects queue metadata. Each CPU pins its candidate logs while deciding. It drops unselected pins before `K_RUN`. No slot lock spans a policy call or a clerk turn. Other CPUs may pin the same offer. A losing `K_RUN` sets one bit on the original log entry, drops its pin and leaves the new placement alone. After a timer stop the next generation is visible to Keel before the winner updates the queue. Dispatchers reject that mismatch until the winner publishes the matching placement. Queue age, victim selection, retry, tracing and the [test barrier](../native/race.h) are EL0 code. The kernel's claim, timer and debit mechanisms are unchanged.

The transport loads a candidate into the spare address space before changing the selection. Each CPU's [private pair](../native/schedule.h) has its own EL0 lock. The dispatcher holds it while selecting a policy, making a call and handling a possible retry. It releases the lock before attempting the selected generation. Only dispatchers using the optional shared pair also acquire that pair's lock. Transport yields while waiting for a particular pair during replacement. A failure publishes the old service's receipt with release ordering. Transport can read it with acquire ordering and settle the bill without taking locks on other CPUs. A previously committed turn keeps its issuer and migration target. The transport retires the old service and sends a separate bill to SQLite. [Run the live replacement](../LOADER.md#who-pays-for-the-scheduler) to see the boundary in the actual receipts.

### Limits of the prototype

CPU count and program capacity are independent. Every CPU has a resident EL0 dispatcher. The 23 execution contexts cover eight clerks or supervisors, four network actors and eleven policy slots. Ten can hold installed or standby policies for any online CPU or the shared pair. The eleventh lets the transport load a replacement. The [worker](../storage/live.inc) declines excess installations before reserving credit. See [who pays](../BUDGETS.md).

Keel returns the raw start and stop samples for a service call in registers x3 and x2. EL0 selects services and associates the samples with each turn. The message layout and memory windows are fixed. The trusted EL0 dispatcher, transport and loaders run outside program grants. The resident policy time-slices both `spawn` and `spawn-all`. An installed policy serves both clerk paths. Supervisor control uses the resident dispatcher and needs the connection exclusively. Running frames cannot be recovered after guest failure.

The standalone formula and storage test images still use [their own dispatcher](../formula/live.c) with privileged test transport. The link check below applies to the interactive native image only. See [verification scope](../VERIFICATION.md) for the individual SPARK and model-checking results. The C and assembly in this image have no whole-kernel proof.

## Check the boundary

For the desktop and standalone SPARK image, use the [privileged link and proof checks](initial/README.md#boundaries-and-evidence). For the clerk and network guest, run the following from the repository root after [toolchain setup](../README.md#reproduce-on-apple-silicon).

```sh
./native/build.sh
. ./env.sh
aarch64-elf-size -A build/native/guest.elf
sh kernel/check-layout.sh
CADET_ACCEL=hvf ./spaces/repl.sh --fresh native/smp.fnl
CADET_ACCEL=hvf ./spaces/repl.sh --fresh native/percpu.fnl
CADET_ACCEL=hvf ./spaces/repl.sh --fresh native/deadline.fnl
CADET_ACCEL=hvf ./spaces/repl.sh --fresh native/policy.fnl
CADET_ACCEL=hvf ./spaces/repl.sh --fresh native/eight.fnl
CADET_ACCEL=hvf ./spaces/repl.sh --fresh native/parallel.fnl
CADET_ACCEL=hvf ./spaces/repl.sh --fresh native/routes.fnl
```

The [linker script](../policy/map.ld) assigns privileged code to `.kernel` and the built-in user code to `.user` and `.dispatcher`. [The build check](check-layout.sh) verifies input object placement and checks the clerk kernel's C dependencies. Inspect `build/native/guest.map` for individual symbols. Section sizes include padding and read-only data. Writable state, stacks, translation tables and separately loaded actors have separate footprints.

[The policy test](../native/policy.fnl) changes direction and turn length within a single guest boot. Both scheduler ELFs are external to the boot image. Changing the resident fallback still takes a new build. See [the model and Lean results](../VERIFICATION.md#live-scheduler-replacement) for the accounting assumptions.

[The native check](../native/check.sh) also runs a 190 ms clerk with a 3 ms grant on each CPU. It checks the elapsed guest interval as well as the charge. A late voluntary reply with the charge capped at 3 ms would fail the elapsed-time check.
