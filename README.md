# Keel · Cadet’s AArch64 microkernel prototype

**[Double-click Cadet](mac/README.md)** · Run `./tools.sh` and `./mac/build.sh`, then open `build/mac/Cadet.app`. One multicore Keel guest runs the clock, simulation and SQLite services. Edit a third clock from the Fennel prompt and keep it across boots. The local app uses Apple Virtualization.framework and runs without QEMU or Python.

**[Download the Apple silicon preview](https://github.com/Leimy/Cadet/releases/tag/v0.1.0-alpha.1)** · [Verify and run](release/README.md) the prebuilt Fennel shell and Drawterm desktop on macOS 15 or newer. The desktop uses Python 3 and QEMU. The first native build fetches GNAT. This developer preview is not notarized.

**[Build on Apple silicon](#reproduce-on-apple-silicon)** · Try the hosted shell with just Apple’s command line tools, or build the live desktop with the prebuilt GNAT compilers downloaded by `./tools.sh`.

**[Getting started with Spaces](Getting%20Started.md)** · Catch a stale quote, fork the desktop for one boot, then edit and compile a clock that runs backwards. The first two experiments run in the Mac shell.

**[Run your first SPARK program](display/README.md#run-your-own-program)** · `./display/terminal.sh --program display/sketch.adb` opens a clock, your drawing and a Fennel prompt. Read [the program's offer and its live result](display/README.md#watch-a-service-through-a-space) with `(c.get :station :simulation)` and `(c.get :outputs :simulation)`.

**[Try a desktop for one boot](display/README.md#try-a-desktop-for-one-boot)** · Open `./display/terminal.sh --live`. Fork `:desktop-boot`, try a quieter layout with `(c.boot :quiet)` and merge only the settings you want to keep. Run `(c.boot)` to see the active plan and any pending or rejected trial.

**[Work offline on two desktops](display/README.md#work-offline-with-a-station-space)** · [Build the Cocoa Drawterm fork](display/README.md#build-the-cocoa-drawterm-fork), then attach two saved desks to one resident Station. Fund the network actors, fork `:shared`, disconnect, edit and reconcile over guest UDP. The [resident Station](sql/README.md#the-resident-station) stores the parent in guest SQLite on a VirtIO disk. See why a late writer cannot undo a deletion.

**[Send UDP from Drawterm](display/README.md#send-udp-from-drawterm)** · Start `./display/terminal.sh --live` for the test peer or [connect to a second Station over the LAN](display/README.md#run-against-another-space-station) with `--station stud1.local`. [Start or inspect the resident receiver](net/PAIR.md#keep-a-station-running) from the Mac shell. The clock, simulation and network actors share one VM. Fund the four network actors and try `(c.udp 7001 "Hello from Drawterm!")` at the existing prompt.

**[Review Keel and Cadet](REVIEW.md)** · Trace the kernel boundary, create and fund an actor, reopen its saved state and see what happens when the bookkeeper stops. [Run a remote clerk and recover a missing receipt](BUDGETS.md#one-job-on-another-machine).

**[Kernel source and privilege boundary](kernel/README.md)** · Start with [AArch64 entry](kernel/initial/entry.S) and [SPARK trap handling](kernel/initial/machine.adb). The Drawterm desktop, `:network` and standalone initial-actor examples boot the same kernel image. The [build check](kernel/initial/check-link.sh) rejects privileged C in that image.

Keel checks rights, isolates address spaces and enforces time limits. Cadet actors decide which work to run, what to share and how to publish results.

## Which system am I running?

Run shell commands from `keel-spark`. Type forms in parentheses at the Fennel prompt. See [setup](#reproduce-on-apple-silicon) for the build tools and [the REPL guide](spaces/REPL.md#where-is-my-space) for which launches use your saved data.

| Session and command | What runs there |
|---|---|
| [Hosted REPL](spaces/REPL.md) · `./spaces/repl.sh --demo` | Fennel and [Spaces](spaces/SPACES.md) run on the Mac. The demo creates a temporary `:trial` fork and a `:worker`. No VM starts. |
| [Cadet for Mac](mac/README.md) · `open build/mac/Cadet.app` | AppKit and hosted Fennel. One four-CPU Keel guest by default, persistent guest Spaces and sponsor ledger, up to three drawings. Local vsock only. The optional `--studio` painter still boots once per drawing. |
| [Live desktop](display/README.md) · `./display/terminal.sh --live` | The Mac hosts the shell and [compiler](spaces/compiler.lua). Separate guest actors own the [programs and namespaces](display/README.md#where-does-my-program-live) and [ledger](display/README.md#who-pays-the-bookkeeper). The guest reads `:desktop-boot` and [loads the installed programs](display/initial/space_loader.adb) before the prompt opens. The [initial SPARK actor](net/initial/network_start.adb) sets up the device, starts a scheduler per CPU and a serial actor, then waits. Network actors, drawing programs, the [compositor](display/live/compositor.adb) and the [work queues](display/initial/work_queues.ads) run in guest user mode. |
| [Standalone Keel](kernel/initial/README.md) · `python3 native/initial/run.py hvf --schedule` | A small first program creates a scheduler and a worker. It delegates permission to run the worker without granting access to its private memory. Build with `./native/build.sh --initial`. |
| [Guest formulas](formula/LIVE.md) · `(c.connect :hvf)` | A fixed four-CPU guest runs a Fennel computation on a snapshot of a hosted fork. |
| [Standalone UDP](net/STACK.md#run-the-stack-on-the-desktop-kernel) · `(c.connect :hvf :network)` | From the plain REPL, start the same guest image with just the network services. Build with `./net/initial/build.sh`. |
| [Clerks and UDP](LOADER.md) · `(c.connect :hvf :native)` | One guest runs [clerks](native/clerk.c), [supervisors](native/router.c) and [network actors](net/STACK.md) with the older [privileged C dispatcher](kernel/dispatch.c) and [user-mode scheduler](native/scheduler.c). |
| [Program disk](disk/README.md) or [guest SQLite](sql/README.md) · `(c.disk.open :hvf)` or `(c.sql.open :hvf)` | Separate guests use the older kernel and VirtIO block storage. The SQL profile runs its own [SQLite engines](sql/engine.c) and [bookkeeper](sql/book.c). Opening it does not move the desktop's saved Spaces into the guest. |

The [one-CPU budget probe](PROBE.md) in [src/keel.adb](src/keel.adb) and the other [experiments](#experiment-index) have their own boot paths. See [Cadet design principles](CADET.md), [language choices](LANGUAGE.md) and [verification scope](VERIFICATION.md).

### Watch two CPUs race for one worker

After [toolchain setup](#reproduce-on-apple-silicon), run this without opening Drawterm. Use `tcg` instead of `hvf` for emulation.

```sh
./display/live-build.sh
python3 -Bu display/check-initial.py --outage hvf --cpus 10
```

The [test guest](display/initial/outage.adb) parks CPU 1 after a worker yields and exhausts the scheduler on CPU 0. Two other schedulers see the same queued continuation. Expect at least one losing claim, seven more worker turns, the result 42 and one refund. The winner can vary. [How stealing works](kernel/initial/README.md#can-work-continue-without-cpu-0) explains why queued work can continue while new desktop input and pictures wait for CPU 0.

## Try Cadet

For a hosted session on the Mac, run `./policy/host.sh` once, then `./spaces/repl.sh --demo`. Follow [Why work in a Space?](spaces/SPACES.md) to fork a quote and publish selected changes. Omit `--demo` to use your saved collection.

The prompt acts as `:user`. Start with `(c.station)`. Here `c` is short for `cadet`. The `:source` field tells you whether the overview came from the host or a running guest client. [Explore what a worker can see](spaces/REPL.md#what-can-i-see) and try `(cadet.describe :driver)` in the SQL guest. Inspect `(cadet.resolve :user :work)` to see the actual Space behind a [local name](spaces/REPL.md#what-are-the-real-names). Use `(cadet.resolve :user :ledger)` to see which ledger receives deposits. Inspect `(c.show :ledger)` and [reuse a deposit name safely](BUDGETS.md#reuse-a-deposit-name). [Give a native clerk permission to spend](BUDGETS.md#give-a-clerk-spending-rights) without letting it create credit or inspect the balance.

## Choose a CPU count

The live desktop and native REPL guests default to **4 vCPUs**. Choose **4–36** at boot, subject to host support. Set `CADET_CPUS=10` before a command to change its default. An explicit count wins. The standalone `native/initial/run.py` and `display/check-initial.py --outage` tests use `--cpus` and default to four independently of that variable. No kernel rebuild is needed.

| Session | Example |
|---|---|
| Live clock and simulation | `./display/terminal.sh --live --cpus 10` |
| REPL and native demos | `CADET_CPUS=10 ./spaces/repl.sh --fresh native/eight.fnl` |
| SPARK kernel with network actors | `(c.connect :hvf :network 10)` |
| Native clerks and network actors | `(cadet.connect :hvf :native 10)` |
| Program disk or SQL | `(cadet.disk.open :hvf 10)` or `(cadet.sql.open :hvf 10)` |
| Network peer | `CADET_CPUS=10 build/net/peer hvf sleep` |
| [Two UDP guests](net/PAIR.md) | `python3 net/pair.py --cpus 10 --peer-cpus 6` |

`(cadet.cpus)` tells you the launch default. Read `:cpus` on the boot reply or `(cadet.display)` for the actual online count. Close a guest before resizing it. The program disk and SQL examples boot separate guests with the older clerk kernel.

The desktop has three client channels plus the compositor at every CPU count. The clerk and network guest has eight clerk slots, ten loaded scheduler programs plus one replacement slot, and four actors in the network stack. The [older Lua guest](formula/LIVE.md) without `:native`, fixed-role experiments and the no-NIC race and CPU-loss fixtures still use four CPUs. The one-shot Apple Virtualization painter uses one. Their boot code and tests rely on those roles.

## Edit a program on a native disk

Run `./disk/build.sh`, then `./spaces/repl.sh --fresh`. [Grant the editor a fork](disk/README.md), change the program and reopen it after a guest reboot. The storage service checks publication rights. The Mac still hosts the CPU ledger.

## Run SQLite inside Keel

Build with `./sql/build.sh` and [send SQL from Fennel](sql/README.md). Separate SQLite actors store application data and [guest CPU accounts](sql/README.md#who-pays-for-the-first-lookup) on a dedicated VirtIO disk. Run `python3 -Bu sql/check.py hvf` to crash disposable guests before and after commit and check recovery.

## Draw on Keel

Run `./display/terminal.sh --live` for a clock and particle simulation in [the Drawterm Fennel terminal](display/README.md). Click [Funding](display/README.md#fund-an-actor-with-the-mouse) to check accounts and grant CPU time, even when every picture has stopped. The guest saves edits, compiled programs and bindings in `.cadet-live/spaces.raw` and accounts in `.cadet-live/sponsors.raw`. [Automatically start your edited clock](display/README.md#reopen-a-saved-clock) with `(c.put :desktop-boot :extra :utc)` before rebooting. Use `--live --fresh` for a disposable desktop. [Add a third surface and load a UTC clock](display/README.md#load-a-utc-clock-without-rebooting) while both keep running. The [hosted compiler Space](display/README.md#edit-source-with-the-hosted-compiler) accepts stored source or a file and returns an AArch64 ELF. You can also [move the clock](display/README.md#move-the-clock-or-run-two-clocks) or [restart the simulation and try sending a late message](display/README.md#restart-without-rebooting).

For the single-CPU Apple Virtualization painter, run `./display/terminal.sh --demo` and press **Return** to repaint the sky over VirtIO vsock.

## Try native networking

For an open Drawterm session, use [the desktop instructions](display/README.md#send-udp-from-drawterm). For a headless test, the [network profile](net/STACK.md#run-the-stack-on-the-desktop-kernel) boots the same kernel from a plain REPL. The guest replies `HELLO, KEEL!` on a private Ethernet link.

```sh
./net/initial/build.sh
./spaces/repl.sh --fresh
```

```fennel
(cadet.connect :hvf :network)
(cadet.deposit :uplink 240 :start)
(cadet.deposit :web 60 :start)
(cadet.refuel :nic :uplink 80 :driver)
(cadet.refuel :ipv4 :uplink 80 :ip)
(cadet.refuel :udp :uplink 80 :transport)
(cadet.refuel :application :web 60 :service)
(cadet.udp 7001 "Hello, Keel!")
(cadet.network)
(cadet.disconnect)
```

Network actors start with zero credit. Here `uplink` pays for the NIC, IPv4 and UDP, and `web` pays for the application. [Exhaust a grant and resume a packet](net/STACK.md#run-out-of-credit-and-resume-a-packet) with `CADET_NET_PROFILE=network ./spaces/repl.sh --fresh net/refuel.fnl`.

[Choose the guest size](#choose-a-cpu-count). Use `(cadet.connect :hvf :network 10)` for ten. For up to eight clerks alongside the four network actors, build and connect to the [older mixed guest](net/STACK.md#use-the-repl-and-the-nic-together). [Who pays for CPU time?](BUDGETS.md) explains deposits, grant limits and what happens when credit runs out.

The original Ethernet tests and shared dispatch allowance exercise the mixed guest. To run them in a fresh VM, use

```sh
./net/stack-build.sh
build/net/peer hvf udp 7001 "Hello, Keel!"
build/net/peer hvf sleep
```

The guest replies `HELLO, KEEL!` on a private Ethernet link. The [sleep test](net/STACK.md#what-wakes-a-quiet-guest) checks that every online CPU can wait without an alarm, wakes them with serial and Ethernet input separately, and shows who pays for an unbound port and a valid request. Use port 7000 for echo or run `build/net/peer hvf stack` to see ARP, ping, UDP and four CPU receipts. Run `python3 net/bench.py hvf 8` to [compare untimed waits against three timer controls](net/STACK.md#measure-a-remote-wakeup). The [earlier two-actor guest](net/README.md) explores lending a packet page.

Try [exhausting the shared dispatch allowance](BUDGETS.md#try-recovery-at-the-repl) with `./spaces/repl.sh --fresh native/system.fnl`. Each CPU can sleep through unused periods. A separate recovery reserve pays for an early refill when work is waiting.

## Two guests over UDP

After `./net/initial/build.sh`, run `python3 net/pair.py --initial --cpus 10 --peer-cpus 4 --drop` for two local guests on the SPARK kernel. Refueling the receiver completes a pending packet. Deliberately dropping a later packet leaves the caller waiting.

For the mixed guest, run `python3 net/pair.py --drop` after `./native/build.sh`. To include shared dispatch exhaustion on a second Apple Silicon Mac with existing SSH access, run

```sh
python3 net/pair.py stud1.local --portable --cpus 10 --peer-cpus 36 --system --pause --drop
```

[Follow the two-guest experiment](net/PAIR.md). Both guests build and validate their own UDP packets. The receiver first exhausts shared dispatch credit. The REPL restores it before the automatic deadline. The application then runs out of its own credit. Press Return to refuel it, collect the original reply and compare that delay with a deliberate packet loss. The harness uses temporary collections and a direct UDP link on the test network.

For a live view, add `--drawterm "build/drawterm-cadet/drawterm"` with the [Cocoa device export build](net/DRAWTERM.md). The Mac draws the guests' receipts. Both guests use [SPARK to validate incoming UDP datagrams](LANGUAGE.md#why-is-some-networking-in-c).

## Reproduce on Apple silicon

Start in Terminal on an Apple silicon Mac. Install [Apple’s Command Line Tools](https://developer.apple.com/documentation/xcode/installing-the-command-line-tools/) with `xcode-select --install` if needed. Wait for installation to finish. The first build downloads dependencies.

```sh
git clone --branch codex/keel https://github.com/Leimy/Cadet.git keel-spark
cd keel-spark
```

Already cloned? Run the following commands from the directory containing `tools.sh`.

### Try Spaces without GNAT

The first two [Getting Started](Getting%20Started.md) experiments run entirely on the Mac. This builds Lua and prepares Fennel.

```sh
./policy/host.sh
./spaces/repl.sh --demo
```

At the prompt, `(c.get :trial :total)` should return `42`. Press Ctrl-D to exit. You can skip this step if you want the desktop.

### Build the Mac app

On macOS 15 or later, build and open the local Virtualization.framework desktop.

```sh
./tools.sh
./mac/build.sh
open build/mac/Cadet.app
```

See [the app guide](mac/README.md) for a clock you can edit and keep across boots. The app runs without the build tools. Its first request to compile a program fetches the pinned cross compiler.

### Build the live desktop

The following commands are for Drawterm and the networked board.

Check that `python3 --version` works. Install [QEMU](https://formulae.brew.sh/formula/qemu) if needed, for example with `brew install qemu`. The launcher looks for `qemu-system-aarch64` on your path. These commands build Keel, its guest programs and the [Cocoa Drawterm fork](display/README.md#build-the-cocoa-drawterm-fork) with graphical `-D` support.

```sh
./tools.sh
./display/live-build.sh
git clone --branch leimy https://github.com/Leimy/drawterm.git build/drawterm-cadet
git -C build/drawterm-cadet checkout --detach d874889eb3b438c2f31e91915cf5e4d0a1763c1f
CONF=osx-cocoa make -C build/drawterm-cadet -j4
./display/terminal.sh --live --desk practice
```

Look for a clock, bouncing balls and the Fennel prompt. This is the saved practice desk in [Getting Started](Getting%20Started.md#3-fork-the-desktop-itself). No remote peer or 9vz launcher is required. Close with Ctrl-D at an empty prompt. Next time run just the last line.

### Where GNAT comes from

[`tools.sh`](tools.sh) downloads **prebuilt binaries** from [Alire’s GNAT FSF release](https://github.com/alire-project/GNAT-FSF-builds/releases/tag/gnat-16.1.0-1). It checks SHA-256 digests and unpacks them under `.tools/`. The build scripts find them there. You can leave your system compiler and shell profile alone.

| Binary | Job |
|---|---|
| [GNAT 16.1.0 for macOS arm64](https://github.com/alire-project/GNAT-FSF-builds/releases/download/gnat-16.1.0-1/gnat-aarch64-darwin-16.1.0-1.tar.gz) | Compiles the Ada parts of the Mac storage helper. |
| [GNAT 16.1.0 for AArch64 ELF](https://github.com/alire-project/GNAT-FSF-builds/releases/download/gnat-16.1.0-1/gnat-aarch64-elf-darwin-aarch64-16.1.0-1.tar.gz) | Runs on the Mac and builds Keel and guest programs, including edits sent to the compiler Space. |

The script also fetches GNATprove 16.1.0, GPRbuild 26 and the pinned [bare-metal System declaration](https://github.com/AdaCore/bb-runtimes/blob/854b50ec30e7abb1874e56e0a1c5b32b76d40137/src/system/system-xi-arm.ads). Allow about 600 MB of downloads for the four archives and 2.3 GB on disk for the tool cache. To share a cache across checkouts, export `KEEL_TOOLS` as an absolute directory before running the setup, build and launch commands.

See the [original probe notes](PROBE.md) for the minimal Ada runtime and register restrictions.

### Other guest profiles

For the [clerk and network guest](LOADER.md), install the system SQLite development headers and run

```sh
./tools.sh
./native/build.sh
CADET_ACCEL=hvf ./spaces/repl.sh --fresh native/steal.fnl
./native/race.sh hvf
./native/outage.sh hvf
CADET_ACCEL=hvf ./spaces/repl.sh --fresh native/percpu.fnl
CADET_ACCEL=hvf ./spaces/repl.sh --fresh native/deadline.fnl
CADET_ACCEL=hvf ./spaces/repl.sh --fresh native/policy.fnl
CADET_ACCEL=hvf ./spaces/repl.sh --fresh native/eight.fnl
CADET_ACCEL=hvf ./spaces/repl.sh --fresh native/parallel.fnl
CADET_ACCEL=hvf ./spaces/repl.sh --fresh native/routes.fnl
```

Each test creates a disposable collection. [Work stealing](LOADER.md#work-stealing) lets an idle CPU resume a queued clerk while another scheduler is stuck. The race test synchronizes two dispatchers on one saved frame and checks for a single debit. [Recovering a running clerk](LOADER.md#recovering-a-running-clerk) powers off a guest CPU, replays from the last checkpoint and separately tests a late reply from a returning CPU.

[One scheduler per CPU](LOADER.md#one-scheduler-per-cpu) hangs CPU 2's policy and checks that three peers keep scheduling while only CPU 2 promotes a backup. [Decision deadlines](LOADER.md#give-each-decision-a-deadline) interrupt a hung policy and hand the pending decision to a separately sponsored backup while eight clerks run. [Who pays for the scheduler?](LOADER.md#who-pays-for-the-scheduler) switches between two funded policies during a run, then exhausts a third and checks that all eight clerks finish. [Eight clerks on four CPUs](LOADER.md#eight-clerks-across-cpus) shows migration and per-sponsor billing. The [parallel example](LOADER.md#run-two-clerks-concurrently) runs two clerks against separate forks, measures overlap and exhausts one grant. The last test loads a sponsored supervisor, revokes its permit during execution and runs a clerk against the worker's selected fork. Use `tcg` for emulation. For interactive use, start `./spaces/repl.sh` and enter `(cadet.connect :hvf :native)`. Follow [the walkthrough](LOADER.md#choose-code-data-and-settings) to create the actors and bindings.

The build [checks the native link map](kernel/check-layout.sh). For the desktop and `:network` kernel, run `./kernel/initial/prove.sh` and [the model suite](VERIFICATION.md). Run `./prove.sh` separately for the original SPARK model. See [the probe notes](PROBE.md) for the one-CPU build, proof and timings.

## Generated files

Run `./clean.sh` to preview disposable test directories. Stop tests before using `./clean.sh --apply`. It targets named scratch directories under `build/` and leaves saved Spaces, interactive demo and fresh collections, tools, built images and proof reports in place.

## Experiment index

The guides below document independent programs and measurements. Their fixed CPU counts, grant sizes and call numbers apply to that experiment. Links into `build/` point to local reports and images produced by the corresponding checks. A fresh checkout has no generated reports.

### IPC and address spaces

- [Two-context IPC](ipc/README.md) now exercises call and reply. The [MMU experiment](mmu/README.md) compares shared and separate user mappings. The later [formula guest](formula/README.md) exercises timer preemption. See the [debugging design notes](DEBUGGING.md) for handling a fault during budget donation.
- [Revocable endpoint handles](caps/README.md) add a protected slot lookup and epoch check. A separate demo sends a call-only grant in a reply and revokes it.
- [Nested IPC and cancellation](nested/README.md) donate one budget through a mux to a compiler and interrupt a spinning worker for a timeout or explicit client cancellation.
- [Two live clients and one persistent mux](mux/README.md) cancel one request, charge bounded cleanup to its caller and compare scheduling the other client before and after cleanup.
- [Supervisor recovery in userspace](recovery/README.md) tests a finite maintenance fund under repeated cancellation, alias handles, abandoned reservations and a stuck recovery job.

### CPU grants and call chains

- [One-use CPU grants](display/README.md#reuse-a-reference-without-replaying-a-grant) let a holder spend or surrender one reservation. Compact a sponsor's display receipts and reuse a label while delayed requests remain stale.
- [Revocable budget capabilities](budget/README.md) interrupt a child or grandchild, reclaim unused ticks once and test a separate sibling grant. A TLA+ model explores remote stop acknowledgement.
- [Changing a parked actor’s sponsor](refuel/README.md) resumes one interrupted child on a different actor’s budget and checks the return address, registers, stack and both accounts.
- [Changing sponsors during nested IPC](relay/README.md) preserves both reply tickets, measures blocked time separately from donated execution and tests cancellation after funding.
- [Funding the mux after the compiler replies](delivery/README.md) exhausts the return reserve, resumes the same mux twice and tests cancellation at zero credit.
- [Interprocess tail calls](tail/README.md) move one reply right to the compiler and race cancellation against direct delivery while the mux serves another client.
- [Four servers on one donation](pipeline/README.md) follows one affine reply right and budget through three forwards and compares cancellation instruction traces at every depth.
- [Fork/join with partial completion](forkjoin/README.md) settles finished workers immediately and compares cancellation across group sizes and completion counts.

### Multicore execution

- [One initial actor on multiple CPUs](kernel/initial/README.md#one-actor-on-multiple-cpus) covers the SPARK desktop. [Work stealing](VERIFICATION.md#desktop-work-stealing) tests two contenders and an exhausted coordinator. The separate [serial cutoff test](VERIFICATION.md#independent-service-budgets) checks exact output after resumption.
- [Userspace quorum and two-CPU revocation](quorum/README.md) move voting to EL0 and measure how long a remote stop takes. The [grant specification](quorum/SPEC.md) separates accounting from the machine port.
- [Two CPUs race reply and cancellation](duplex/README.md) with a per-call decision and a single accounting owner. [Actor activation](duplex/ACTORS.md) exercises one protected server template.
- [Two callers race for a dormant actor](passive/README.md) with independent grants, a migrating receive continuation and timer expiry on either CPU.
- [Four CPUs and priority inheritance](inversion/README.md) let a userspace scheduler boost the compiler during a background build while Keel preserves the original payer.
- [Remote cancellation during priority inheritance](inversion/WITHDRAWAL.md) interrupts the compiler and lets userspace decide whether the remaining waiters still justify a boost.
- [Delayed interrupts across compiler handoff](inversion/EPOCHS.md) use dispatch epochs to preserve the new caller’s timer and continuation while an old notification is acknowledged.
- [Concurrent cancellations and versioned dispatch](coalesce/README.md) exercise a C scheduler and C++ actor on four CPUs. See the [userspace ABI](coalesce/USERSPACE.md) and [model verification report](VERIFICATION.md).
- [Helping a stalled sender](coalesce/HELPING.md) lets a second CPU ring the same notification and tests what happens when both send.

### Policy and supervision

- [Lua and Fennel scheduling policies](policy/README.md) run in a separate EL0 address space with a hardware deadline, a domain reserve and C fallback.
- [Supervising the supervisor](policy/GUARD.md) uses a small Sextant library in Fennel to bind a separately funded recovery actor. A four-CPU guest forces failures in both actors.
- [External supervision](relief/README.md) races two recovery capabilities and installs one replacement with its sponsor's credit.

### Spaces, storage and native actors

- [What an actor may do](CADET.md#who-can-do-what) covers mapping, sharing, delegating, withdrawing rights and paying for work. [The drawing example](display/README.md) binds the same local name to different surfaces.
- [Persistent namespaces](spaces/REPL.md#fork-a-namespace) and [offline edits](spaces/COMPACTION.md) explain how to return after compaction and preserve conflicts.
- [The native loader](LOADER.md) runs separately linked programs. The [transport](native/transport.c) hands code to the [ELF loader](native/loader.c). The [runtime](native/runtime.c) supplies the actor's calls. Follow [time slicing](LOADER.md#eight-clerks-across-cpus), [work stealing](LOADER.md#work-stealing) and [recovering a clerk](LOADER.md#recovering-a-running-clerk).
- [The hosted Space](spaces/README.md) replays recovery reports over loopback TCP and exercises cursors, lost replies, duplicate suppression and generation changes.
- [A Space formula on four CPUs](formula/README.md) exhausts a sponsor's timer grant while the writer continues. Refueling resumes the interrupted Lua call. A newer rate invalidates the old result.
- [Talk to a running guest](formula/LIVE.md) from Fennel. Use a fork to keep working through disconnection and [reconcile changes at merge](spaces/OFFLINE.md).
- [Boot twice, compute once](storage/README.md). The guest loads a Fennel program from a hosted SQLite Space. Sponsor balances survive reboots. Kill the server during publication and recover the paid answer without another charge.
- [Disconnect during a native job](LOADER.md#disconnect-and-come-back). Leave a funded clerk running, reopen the REPL and collect its saved answer.
- [Revoke a running supervisor](LOADER.md#revoke-a-running-supervisor). Keel checks the delegation on the final system call, with the supervisor and clerk in separate address spaces.
- [Mount a worker’s namespace](spaces/REPL.md#mount-a-namespace-or-delegate-one-change) and let a supervisor redirect work without handing it a data view.
- [Restart with two workers](LOADER.md#restart-with-two-workers). Fork a saved actor namespace, redirect its work and run both clerks on separate quotes.
- [Run a native clerk](LOADER.md). Link an AArch64 ELF with `libcadet.a`. Fork the program or its data, then change the executable while the native guest stays up.
- [Recover a paid native clerk](storage/NATIVE.md). Kill the SQLite server during publication, restart it and boot a new guest. Import the paid answer into the original fork without running the clerk twice.
