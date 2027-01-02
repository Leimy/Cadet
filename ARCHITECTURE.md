# What does Keel actually do?

Open a quote, change the rate and click **Recompute**. The Mac shows the saved Fennel function. The guest saves the result. Keel knows neither the price nor the meaning of a Space.

This is a map of the **Apple silicon desktop**. Some [earlier experiments](kernel/README.md) boot other kernels.

| Where | What lives there |
|---|---|
| Mac | AppKit windows, optional Mac tools prompt, hosted formula and document logic, optional compiler, controller and Apple Virtualization |
| Guest user mode (EL0) | Initial actor, schedulers, loader, console driver, drawing programs, display service, bookkeeper, Space collection, guest Fennel prompt and optional network actors |
| Guest privileged mode (EL1) | Keel's actor contexts, grants, page mappings, dispatch, timing and interrupt mechanisms |

On the regular desktop the [guest interpreter](net/web/repl.c) receives input and a display snapshot through read-only pages. It writes answers and storage requests on two other pages. [Desktop](display/initial/desktop.adb) schedules it with a per-line allowance and brokers a single environment operation to the [collection](display/collection.c). The [SPARK environment code](disk/environments.adb) checks revisions before SQLite saves the result. Keel only supplies ordinary actor, mapping and dispatch operations.

In the separate [HTTP experiment](net/web/README.md#where-the-prompt-runs), the guest also runs the Fennel compiler, prompt and dependency checks at EL0. Its SPARK storage actor checks revisions before committing a merge. The Mac relays terminal input and loopback traffic. These are separate launch profiles with different disks and commands.

## The entire privileged link

Read [the link command](mac/board.sh). These are its five inputs.

- [entry.S](kernel/initial/entry.S) starts cores, enters and leaves user mode, handles traps and interrupts and switches machine state.
- [Machine](kernel/initial/machine.adb) maintains actor identities, saved contexts, ownership and run rights. It checks requests, switches actors, accounts for elapsed ticks, handles deadlines and faults, and delivers wakeups.
- [Grants](kernel/initial/grants.ads) defines the checks for constructing actors, delegating dispatch, charging time and binding devices.
- [Regions](kernel/initial/regions.adb) describes permitted address mappings, including shared pages and board-specific device windows.
- [memory.S](native/memory.S) supplies low-level memory operations.

The [build check](kernel/initial/check-link.sh) rejects other inputs, including privileged C. There is still board knowledge here. There are 48 actor slots, fixed device windows, eight notification ports per actor and special authority for the initial actor and its designated service issuer. The small kernel has real limits. A new desktop formula needs no change to any of them.

## From one actor to a desktop

1. The [boot image](mac/pack.lua) supplies the kernel, initial user program, bootstrap storage programs and board settings. Keel starts **one** actor with construction and console rights, 47 spare slots and an initial 4 ms allowance per 16 ms window. Boot authority comes from this trusted configuration. No database has to open first.
2. [Init](mac/board/network_start.adb) configures the devices. [Launch](display/initial/launch.adb) creates a CPU 0 coordinator, a console actor and one scheduler for every other online CPU. They share code and have separate writable memory. Init starts the secondary schedulers, then waits inside a synchronous run of the coordinator.
3. The [coordinator](display/initial/desktop.adb) starts separate SQLite actors for the bookkeeper and collection. The [loader](display/initial/space_loader.adb) resolves the boot Space and program bindings. User code checks images, requests mappings and gives schedulers permission to run workers. The run right alone grants no access to private worker memory or refunds.
4. [Schedulers](display/initial/services.adb) look for local work, then steal queued work. They atomically claim a queue entry before reading the worker identity. Keel independently checks the live identity, permission, state and credit. A normal worker turn lasts at most 2 ms. Each scheduler gets 4 ms per 10 ms window. CPU 0 still coordinates admission, console input and presentation. Other CPUs can continue published work during a coordinator cutoff.

The [guest issuer](display/initial/desk_book.adb) arranges native grants and settlement. The [disk service](display/initial/disk_service.adb) can supply a bounded recovery reserve to finish an operation. This breaks the circular dependency of needing SQLite to fund its next lookup. A periodic allowance can be checked on demand. Idle cores can wait for a wakeup or deadline without a periodic accounting tick.

## What can restart?

The [vsock driver](mac/README.md#when-a-driver-dies) can restart during a live session. Its supervisor waits for device reset before reusing DMA memory. The NIC and disk drivers also run in user mode, but their [device bindings](kernel/initial/machine.adb) stay pinned for the boot. They have no equivalent supervised replacement path yet.

`:desktop-boot` selects user programs after Keel starts. The packaged [boot image](mac/pack.lua) supplies the desktop kernel. The optional [kernel lab](mac/WARM.md) loads a replacement from the guest collection while the desktop runs. The SPARK coordinator settles the old actors and drains devices. Keel parks the other CPUs and probes the candidate with a 250 ms deadline. A fault or timeout during that probe triggers one attempt with the saved kernel. AppKit, the VM and the lab’s hosted Fennel process stay alive. The new desktop reads its boot plan and ledger from the same disks.

The [reboot test](mac/reopen.sh) can rehearse switching kernels with a local copy of the original Preview 6 archive. It boots Preview 6, the candidate, then Preview 6 again on private test disks. Both use the same common user programs. Only the candidate includes the extra 4 MiB interpreter image, which lies beyond the Preview 6 boot extent. The saved clock runs without recompilation. The last boot reads a write from the candidate and rejects a driver handle from that boot. Each step creates a new VM. This tests disk compatibility and stale handles. The desktop still needs a way to quiesce active devices and restore application state before it can use the warm handoff.

```sh
./mac/reopen.sh "$PWD/build/mac/Cadet.app" --upgrade /path/to/Preview6/Cadet-arm64.zip
```

## How two actors talk

There are three distinct parts to guest interprocess communication (IPC).

**Data travels in mapped pages.** For example, the collection actor sees a read-only request page and a writable reply page. The coordinator writes a request, publishes a sequence number, signals the actor and checks the reply sequence before consuming it. [Pages 18–19 and 20–21](display/initial/disk_service.adb) keep bookkeeper and collection traffic separate. Their user code defines the message format. Only selected pages are shared.

**A notification says to look.** An authorized issuer wires a port to a live identity. A notify operation signals that peer. A pending bit can remember a signal before a wait, so several signals can coalesce. A receiver must inspect its data to know how much work exists. A wakeup supplies no credit. Sleeping schedulers can be woken with an interprocessor interrupt.

**Running takes separate authority.** A scheduler traps into [Machine.Run](kernel/initial/machine.adb) with a target and turn limit. The caller waits while the target runs on that CPU. Yield, timeout, exit or fault returns control. The operation named `Send` starts execution on another CPU from CPU 0. It carries a dispatch request, not an application message. See the [trap veneers](display/initial/ports.S) and the [kernel walkthrough](kernel/initial/README.md).

**When can I reuse a buffer?** A normal shared-page producer must wait until its peer is finished. A notification alone says nothing about ownership. In the [opt-in IPC trial](mac/IPC.md#who-can-write-after-publication), a move withdraws the old mapping across CPUs before granting the new one. The generation advances like a Space revision. A [seal](mac/IPC.md#seal-share-and-fork-a-buffer) makes that change permanent for the rest of the boot. Readers share the same bytes. An editing actor keeps its changed pages privately.

## Follow one Recompute

1. [AppKit](mac/document.inc) shows the source, sponsor and instruction balance. The [session adapter](mac/document-session.inc) sends the selection and both document revisions to the same owner REPL that accepts typed commands.
2. [Document logic](mac/documents.lua) checks those revisions. If a parent dependency moved, it forks the current parent and leaves the old draft intact. [The hosted evaluator](spaces/formulas.lua) runs the saved function against the session's Space view. A read records the field version and its dependencies. Reading two fields doesn't require two guest round trips.
3. [Collection code](spaces/collection.lua) sends the result and its read set together through the controller and VirtIO socket. The [guest collection actor](display/collection.c) commits to SQLite on the virtual disk. The Mac applies the journal update after the guest confirms it.
4. **Publish selected** separately [checks the versions](spaces/inputs.lua) against the fork point, draft and parent, including the version of the function. A changed function can make the answer stale even when the numbers agree.

The owner grants **hosted Lua instructions** per Space and function version. The evaluator counts the invocation and tracked reads. Compilation, journal I/O and the meter itself are outside that counter. Native CPU grants are accounted in guest ticks. The two balances are independent. Use trusted Fennel only. The hosted session has the Mac user's authority.

## Is it fast?

The [IPC benchmark](mac/IPC.md) times an in-guest request and reply across two address spaces with a dedicated user program. Retaining translations cut the median on a four-vCPU guest with one busy pair from **875 ns to 292 ns**. Four busy pairs now complete **2.51 million exchanges/s** in aggregate. Ten reach **1.44 million/s**. The global trap lock still limits scaling. The desktop measurements below include the Mac.

On an Apple M5 running macOS 27.2.1 with four virtual CPUs, the five fresh tour runs below used default drawings and no network. Each `(c.measure)` does one warm-up and 101 timed `(c.display)` calls. The [timer](mac/profile.lua) takes the 51st and 96th sorted observations.

| Microseconds per status call | 1 | 2 | 3 | 4 | 5 |
|---|---:|---:|---:|---:|---:|
| Median | 113 | 109 | 105 | 107 | 106 |
| p95 | 148 | 185 | 203 | 215 | 174 |

The [REPL](spaces/guest.lua) contacts the [controller](mac/controller.c) over a local socket. [Status](mac/live.lua) goes through the [host bridge](storage/resident.inc) and [guest transport](storage/network.inc) to the running guest and back. The middle response took about a tenth of a millisecond. This is a small warm status request. It excludes boot, window drawing, formula evaluation and a durable SQLite write. It gives no isolated kernel IPC time.

The VM stays up, pages are already mapped, and the protocol transfers a small request. These are plausible reasons the interaction feels quick. We have not measured their individual contributions. To reproduce from a source build, run the following in the project directory.

```sh
for run in 1 2 3 4 5; do
  build/mac/Cadet.app/Contents/MacOS/Cadet --tour --smoke | grep median_us
done
```

## What has been checked?

The [queue model](kernel/model/Queue.tla) and [Lean theorems](kernel/model/Queue.lean) cover exclusive claims and wakeups under modeled transitions. [SPARK checks](mac/prove.sh) cover selected kernel, console and driver paths. These checks assume the machine primitives and device contracts. There is no guest IOMMU here. Drivers with DMA, the host, bootstrap and scheduling group have important trust obligations. The [document tests](mac/document-test.fnl) exercise actual guest storage and the hosted evaluator. No formal proof covers the Fennel compiler, AppKit, SQLite or the whole system. See [verification scope](VERIFICATION.md).
