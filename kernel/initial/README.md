# Boot one actor

The board starts one ordinary, preemptible actor. That actor can reserve resources for a child, decide who may run it, then collect its result. **Permission to run a worker gives the scheduler no access to the worker's private memory, result or unspent credit.**

The [live Cadet desktop](../../display/README.md#send-udp-from-drawterm) and [headless network session](../../net/STACK.md#run-the-stack-on-the-desktop-kernel) boot the same kernel with one [initial program](../../net/initial/network_start.adb). The desktop bootstrap also carries the two user-mode storage services. The [mixed clerk/UDP, disk and SQL guests](../README.md) still use their original resident services.

The [Mac app](../../mac/README.md) compiles these privileged sources for the Apple board. The [build script](../../mac/board.sh) links and checks the kernel separately, then links the EL0 desktop. Inspect `build/vz/kernel.map` for privileged inputs and `build/vz/desktop.map` for the serial driver. The desktop console uses vsock. The optional Apple board grant 7 adds a primary device to the base grant 3. The initial actor configures PCI slot 1 and delegates the device once. Keel maps eight RAM pages and four register pages, latches INTID 65 and restricts rearming to that execution. [Network policy, packet handling and charging](../../net/initial/network.adb) remain at EL0.

The Apple [image builder](../../mac/pack.lua) reuses the same 128 KiB privileged prefix for the desktop, private Station and worker guests. The [app check](../../mac/check.sh) compares the bytes in the packaged images. The [VM helper](../../mac/machine.m) supplies a seventh board word for the CPU count, validated in the range 4–36. Bit 0 of the eighth word selects console INTx 71 or 72 because adding a third disk shifts vsock from PCI slot 7 to 8. [Entry](entry.S) powers up consecutive Aff0 IDs and uses the GIC range selector for wakeups above CPU 15. The QEMU board groups CPUs by Aff1. The invariant is that starting and waking a logical CPU both target that same CPU. The mapping is a tested hardware assumption. Each board still boots a single initial actor. The [worker dispatcher](../../linda/farm.adb) chooses how to use the other CPUs.

On the [paired Apple board](../../mac/board/network_start.adb), init configures PCI slots 1 and 5–9. The [EL0 launcher](../../net/initial/network.adb) grants the UDP actor two block DMA pages and one entropy DMA page with their registers. The driver polls them at startup. Keel has no identity, crypto, pairing or storage protocol. The page tables constrain CPU access. This board still trusts the DMA drivers.

## Translation lifetime

Every EL0 page or block is non-global. [Machine](machine.adb) assigns installed programs unique live address-space IDs (ASIDs) in 16–127. A template actor uses 128 plus its slot, up to 175. Init owns 128 for the whole boot. Switching address spaces retains these translations, including across migration.

Under the trap lock, [entry](entry.S) installs the selected root and ASID and synchronizes before unlocking. An idle CPU uses init's permanent root. A parked or throttled actor still owns its CPU and cannot be retired. New leaf grants are restricted to unstarted actors.

- Collection, dropping an installed program and driver reissue detach the old root and invalidate the **old** tag across CPUs before reusing the slot, memory or tag.
- Init removes its setup window and invalidates its own tag before granting the constructor authority. Removing a run right changes the dispatch rule. It does not edit a page table.

The cold boot still flushes local translations. The kernel assumes one inner-shareable domain and stable, identical global supervisor mappings. See the [proof scope](../../VERIFICATION.md#translation-retirement) and [IPC results](../../mac/IPC.md).

## Try it

From `keel-spark`, after [toolchain setup](../../README.md#reproduce-on-apple-silicon), build once. Subsequent runs use QEMU and the checkout’s [Fennel runner](../../host/README.md). Use `tcg` in place of `hvf` for emulation.

```sh
./native/build.sh --initial
./fnl native/initial/run.fnl hvf --schedule
./fnl native/initial/run.fnl hvf --parallel --cpus 10
```

For a disposable Drawterm desktop, use

```sh
./display/live-build.sh
./display/terminal.sh --live --fresh --cpus 10
```

Omit `--fresh` to reopen your usual collection. Choose 4–36 CPUs at launch. The terminal defaults to four unless `CADET_CPUS` is set. The standalone launcher and the headless race below default to four independently. In the Fennel prompt, run `(c.display)` twice. Check the CPU count, advancing frame numbers and separate balances. `(c.show :station)` reads the directory inside the guest.

## One actor on multiple CPUs

1. [Entry](entry.S) starts the other CPUs via PSCI. Each initializes its interrupt controller, timer and private trap stack. CPU 0 waits until they have all joined. Only one address space has an actor ready to run. Other CPUs wait for interrupts.
2. [Machine.Boot](machine.adb) gives the first actor the board's rights, spare contexts and CPU grant. The actor enters user mode on CPU 0. The desktop board additionally gives it staging memory, twenty-two shareable data pages and authority to install images, wire channels and issue grants. Ordinary children start without that authority.
3. [Network_Start](../../net/initial/network_start.adb) configures DMA and then [Start](../../display/initial/start.adb) calls [Launch](../../display/initial/launch.adb) to create one scheduler per online CPU and a serial actor. They share read-only code, with separate page tables, writable memory, stacks, registers and time accounts. Init maps a queue page into the scheduler group and a different exchange page into the serial actor. It gives the CPU 0 scheduler the image and grant endowment and ownership of the other services.
4. Init starts the secondary schedulers with `Send` and calls `Run` on the CPU 0 scheduler. **Init is now waiting.** It spends no credit on the desktop loop. It can regain control if the CPU 0 scheduler exhausts its own allowance, ends a turn, exits or faults. It retains console authority. Its device configuration mappings have been withdrawn.
5. The [CPU 0 scheduler](../../display/initial/desktop.adb) runs the [serial actor](../../display/initial/services.adb) to exchange bytes with the Mac. Only that child receives a console grant. CPU 0 interprets the protocol and [checks each ELF](../../display/initial/images.adb). On the live desktop, init delegates startup to this scheduler. Its bootstrap includes the bookkeeper and collection actor. The [user-mode loader](../../display/initial/space_loader.adb) asks the collection actor to read [`:desktop-boot`](../../display/README.md#reopen-a-saved-clock), resolve drawing namespaces and supply ELFs over private pages before accepting REPL commands. Only user code interprets Space names. Keel seals the staged code and creates an unfunded child. CPU 0 connects its pages and notifications, issues credit and gives each participating scheduler a run right once, at admission.
6. The [secondary schedulers](../../display/initial/services.adb) pick work themselves. Each has its own address space and no mapping of workers' private memory. They trust one another with one queue page. The Mac runs Fennel, the compiler and the Drawterm adapter. The [guest issuer](../../display/initial/desk_book.adb) calls a separate SQLite actor for grants and settlement.

### How does a device reach an actor?

Both the live desktop and the headless `:network` profile use this sequence. The live desktop loads drawing clients alongside the network stack. The headless profile has no drawing actors. A persistent receiver uses one free scheduler slot for its bookkeeper.

1. The [board record](../../display/initial/pack.fnl) selects endowment 3. It requires construction and console rights, a periodic budget and no extra boot images. The fixed DMA area occupies the physical window otherwise used for those images.
2. [Network_Start](../../net/initial/network_start.adb) is trusted user code. It verifies the VirtIO PCI layout, requires `ACCESS_PLATFORM` and sets up SMMUv3 translation for requester 8 to eight DMA pages before enabling bus mastering. It then calls Start. When init endows the service constructor, Keel removes init's setup mappings, including PCI, SMMU and translation tables.
3. The [CPU 0 scheduler](../../net/initial/network.adb) admits four network ELFs from the installed program Spaces on the desktop or through the [serial loader](../../display/initial/receive_image.adb) on the headless profile. It links adjacent actors with data pages and notifications. Only the NIC receives the eight DMA pages and four device register pages. The grant is pinned to that execution until reset. Reusing a context gives the new actor no device rights.
4. The driver arms the line. When CPU 0 takes the level interrupt, [entry.S](entry.S) masks it, advances an event counter and acknowledges it. The scheduler checks the counter across serial and queue waits, wakes the NIC and publishes work. The NIC clears the device status, rearms the line and drains both rings. A wake grants no CPU time. Further packet processing can wait for sponsorship.

The [resident Station](../../sql/README.md#the-resident-station) also uses two polled block devices. Init assigns PCI requesters 16 and 24 distinct translation roots and VMIDs. Their two-page DMA pools start at physical `0x40413000` and `0x40418000`. The application and bookkeeper receive separate register windows, pools and private RX/RW images. The existing pinned-resource operation binds each window once. Neither device requests interrupts. Each driver polls only during a transfer on its own actor's budget.

Keel knows the fixed resource windows and one interrupt line. User code knows the PCI protocol, VirtIO queues, actor order, packets and prices. There is no hot reassignment or device reset protocol. See [checks and assumptions](../../VERIFICATION.md#device-ownership-and-interrupts).

### Can work continue without CPU 0?

**Yes, once the work has been published and peers notified.** CPU 0 used to pick a CPU and delegate the next turn after each yield. It now admits actors and posts external events. Two schedulers get notified using a hint left by the workers. Neither notification assigns a job.

The [queue table](../../display/initial/work_queues.ads) has eight entries. Drawing uses 0–3 and networking uses 4–7. The coordinator admits one batch at a time and drains its outstanding turns before collecting results. Both groups have eight message pages apiece. The serial driver uses page 16 and the scheduler group uses page 17. Pages 18 and 19 carry the private bookkeeper request and reply. Pages 20 and 21 connect the [collection actor](../../display/collection.c). Only the [issuer](../../display/initial/disk_service.adb) runs these two children, outside the shared queue. Each receives its own block device, private SQLite image and CPU grant. A channel belongs to its last executor's queue. A scheduler looks locally first, then steals a queued entry from another CPU. It claims the entry with an atomic compare-and-swap before fetching the actor identity. Keel checks the caller's authority, the actor's state and its credit for each run. A successful turn costs the worker up to 2 ms. A failed claim or an attempt to run a sleeping actor costs the worker nothing.

A turn can wake any connected peer. After a real turn, schedulers recheck the live channels and wake neighbours. If one scheduler was already checking a channel, it preserves the new request when releasing its claim. CPU 0 can take a snapshot or change mappings only when there are no requests or claims left.

If CPU 0's scheduler runs out of time, other CPUs can finish queued turns and run their continuations. CPU 0 still handles serial commands, new frame input, presentation and retirement. Those wait for its next window. Stealing covers queued work. It cannot displace a running actor or recover a claim held by a failed scheduler.

After `./display/live-build.sh`, reproduce the [race](../../display/initial/outage.adb) without a window. Substitute `hvf` for `tcg` to use hardware virtualization.

```sh
./fnl display/check-initial.fnl --outage tcg --cpus 10
```

This test throttles a scheduler. The [clerk checkpoint experiment](../../native/outage.sh) separately models a CPU disappearing during execution. In the desktop test CPU 1 parks after a yield. Two peers see the same entry while CPU 0 is throttled. The test checks one result, seven more turns, a rejected second collection and the refund. See [evidence and assumptions](../../VERIFICATION.md#desktop-work-stealing).

### What happens when serial runs out?

The serial actor has **4 ms of execution every 16 ms** by default. Each scheduler has its own **4 ms every 10 ms**. These are separate ceilings issued under board authority. They do not reserve guaranteed CPU time or draw on the compositor's `:desktop` account. The initial actor uses the board settings for its own startup and gives the driver an independent window with the same parameters.

When the driver reaches zero, Keel saves its frame and returns `No_Time` with the next eligible counter value to the CPU 0 scheduler. An early retry returns that deadline again. The desktop waits on one alarm, then resumes the same transfer. The next window supplies one allowance even if many windows elapsed. **No REPL refuel is required.** With no work, the driver waits for a FIFO interrupt and schedulers sleep until a wake interrupt. No periodic accounting tick runs.

Published work can proceed on other CPUs. The live desktop still relies on serial for new input and pictures, so a stalled link can visibly pause it. The [test coordinator](../../display/initial/exercise.adb) uses the same kernel, bootstrap, driver and local schedulers to run a worker during a forced cutoff. It is linked only in the test image.

For a live placement sample use `(c.display :simulation)`. The `:last-cpu` field is the CPU of that actor's most recent completed turn at the last frame update. It can be absent before the first sample. An actor can move between turns. Sampling two different CPUs establishes placement, while measuring overlapping execution requires timing.

The [parallel test](../../native/initial/parallel.adb) creates three children. Each reports its CPU and the counter at the beginning of a 10 ms turn. The first and last starts must be less than 10 ms apart. It separately tries an occupied actor on a free CPU and a ready actor on an occupied CPU, reuses a slot and runs a fourth child to exhaustion.

## Who can run the worker?

[The launcher](../../native/initial/run.fnl) supplies three trusted, separately linked AArch64 ELFs. All three use the same virtual entry address. Only [the initial actor](../../native/initial/director.adb) starts at boot. The names and responsibilities below are entirely in user space.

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
| `Delegate` · `svc #3` | Only the owner may replace the run set with another of its ready or running children for a ready target. Zero clears the set. The owner retains its own right. No page mapping changes. |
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
| Add runner · `#19` | Apply the same ownership and state checks as `#3`, preserving other grants. The recipient's slot and boot identity must both match. |
| Bind board resource · `#20` | The endowed constructor selects the primary device (0), preloaded images (1, 3) or additional device windows (2, 4). On Apple boards selectors 5 and 6 add two fixed windows used for a third disk and entropy. Selector 7 adds a third boot-pinned image on Apple boards with separate 2 MiB RX and RW blocks. The Apple shared page pool extends through page 25. Desktop user code gives pages 22–25 to the interpreter. Each can be mapped once per boot into an owned, installed, unstarted child. Occupied destinations reject the whole grant. |
| Rearm · `#21` | Only the pinned identity may enable the line. The native runtime's `svc #0` with `x8 = 22` calls the same operation. |
| Read event sequence · `#22` | Init or the endowed constructor may observe the board event count when the device grant is present. |
| Reissue · `#23` | The endowed owner may replace a finished periodic leaf with a fresh execution in the same slot. It keeps the original image, entry argument, rights, remaining ticks and renewal window. Old run grants, links and extra mappings are cleared. Installed programs and constructors are excluded. |
| Bind pair · `#24` | VZ endowment 11 only. Init selects two distinct unstarted children once. Mode 0 gives a writer and read-only peer, 1 gives exclusive ownership starting at revision 1, 2 gives two one-word cells. |
| Move · `#25` | Exclusive owner supplies the current revision. Return the next revision after withdrawing the mapping across CPUs and granting it to the bound peer. Refuse wrap or a disappeared peer. |
| Word · `#26` | Cell mode only. Selector 0 puts one register into the peer's empty cell. Selector 1 consumes the local cell. Full sends and empty receives return busy. |
| Seal · `#27` | The exclusive owner supplies its current revision. Replace its writable block with a read-only mapping, advance the revision and freeze it until shutdown. |
| Share · `#28` | Init presents an owned unstarted execution and the sealed revision to map the same physical block read-only. There is no write or unseal option. |

The [IPC experiment](../../mac/IPC.md#who-can-write-after-publication) reserves one 2 MiB block at VA `0x42000000`, PA `0x72000000`. Pair membership uses execution IDs. Replacement actors cannot inherit the grant. There is no block allocator, automatic recovery from owner death or programmable queue in Keel. Standard desktop and Station grants retain the original trap limit. The VZ kernel linked with these mechanisms grew by 1,040 text bytes and 64 data bytes against the preceding Machine body with the same board objects. [Sealing and sharing](../../mac/IPC.md#seal-share-and-fork-a-buffer) added another 232 text bytes and 16 bytes of static state. All page selection, copying and fork policy stays in user space.

The [Mac desktop supervisor](../../display/initial/services.adb) uses reissue after a console fault. It remaps the exchange page and supplies a fresh port. The driver handles device reset. Keel never parses a batch, allocates a port or decides when to retry.

[User stubs](../../native/initial/ports.S) pass registers only. On entry `x0–x4` carry an application word, rights, spare capacity, ticks and timer frequency. The online CPU count is in `x5` and init receives the period in ticks in `x6`. Creation takes a constructor selector, rights, spare count, ticks, argument and image number in `x0–x5`. The [receipt](../../native/initial/actors.ads) in `x0–x3` holds status, value, the caller's balance and a refund. `Run` normally zeros the value and refund. On a periodic cutoff the value holds the deadline. A fault or timeout is reported without exposing the stopped registers.

The optional large image uses two 2 MiB blocks above the context pool. The first is read-only EL0 code at `0x40a00000`. The second holds private non-executable data and stack at `0x40c00000`. Both deny privileged execution. QEMU loads the trusted extension before boot. Only a small entry ELF travels through the normal loader. The kernel has no SQLite, disk format, PCI programming or Space operations. This fixed layout is a limit of the experiment.

## Recursive creation

```sh
./fnl native/initial/run.fnl hvf
./fnl native/initial/run.fnl hvf --no-create
./fnl native/initial/run.fnl hvf --spare 7 --ms 250
```

[Chain](../../native/initial/chain.adb) uses [Launch](../../native/initial/actors.adb), a user-mode helper that creates, runs and collects a child using the original ELF. In the default run on a 24 MHz guest the first messages are

```text
enter depth=0 rights=3 free=2 ticks=2400000
enter depth=1 rights=3 free=1 ticks=2100000
enter depth=2 rights=3 free=0 ticks=1837500
```

Each row draws from the previous row's grant. `rights=3` combines construction (1) and console access (2). `free=2` means capacity for two more contexts. `--no-create` keeps that capacity but removes the constructor right. Even the first actor receives `Denied`. The last command allows eight instances without rebuilding the kernel.

## Boundaries and evidence

The [board grant](../../display/initial/pack.fnl) at `0x400a0000` has six 64-bit words for rights, spare contexts, milliseconds, extra boot images, the optional endowment and the period in milliseconds. The last two default to zero for the one-shot examples. [Entry](entry.S) and [Regions](regions.adb) establish the first mapping. Each new context has 32 KiB of private data initialized from its image and a cleared 16 KiB stack. The selected code is read-only. Only a console grant maps the UART.

This profile supports 48 live contexts, up to three boot-supplied images and a set of named runners per target. Each target reserves 48 identity words, costing 18 KiB in total. Construction covers any supplied boot image. The desktop has three client channels. At 36 CPUs the full desktop uses all 48 contexts including init, the serial actor, 36 schedulers, the compositor, three clients, four network actors, the bookkeeper and the collection actor. A single lock serializes kernel state transitions, including page-table construction and image copying. The lock is released before any interrupt wait or return to user mode. Revocation takes effect between turns. An owner waiting for its scheduler must regain control first. The timer charges from dispatch through trap entry. Kernel work between those intervals is outside the grants. When the initial actor stops, the board powers off.

```sh
./kernel/initial/prove.sh
./kernel/initial/check-rejection.sh
./net/initial/build.sh
./fnl display/check-initial.fnl
./fnl net/initial/check.fnl tcg --cpus 4
./fnl native/initial/run.fnl tcg --check
./fnl native/initial/run.fnl hvf --check
./fnl native/initial/run.fnl tcg --parallel --cpus 36
```

The [build guard](check-link.sh) checks the full privileged link map and the language and source recorded for each compilation unit before producing the boot image. The only inputs are Machine, Grants and Regions in SPARK, plus AArch64 entry and memory routines. `Convention => C` specifies a calling convention. The [negative test](check-rejection.sh) tries an additional C object and a C object under an allowed filename. The [desktop test](../../display/check-initial.fnl) compares the kernel bytes, checks tickless idle and placement on 4 and 36 TCG CPUs and forces replenishment with a 1 ms allowance every 20 ms. See the [renewal evidence](../../VERIFICATION.md#independent-service-budgets).

GNATprove checks the [transfer and delegation contracts](grants.ads), disjoint backing ranges, page descriptors, initialization and runtime checks. The [audit ELF](../../native/initial/audit.adb) also tests refusal, subtree reclamation and root preemption. The emulated test checks exception traces for the specific data and stack addresses used by the [isolation tests](../../native/initial/isolation.S). The trusted boot inputs, assembly, register transfers, linker addresses and hardware remain outside the proof. These checks do not establish end-to-end isolation or multicore correctness.
