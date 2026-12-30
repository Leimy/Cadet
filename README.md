# Cadet for Apple silicon

**[Download Cadet.app · Preview 6](https://github.com/Leimy/Cadet/releases/download/v0.1.0-alpha.6/Cadet-arm64.zip)** · [Cadet Station.app](https://github.com/Leimy/Cadet/releases/download/v0.1.0-alpha.6/Cadet-Station-arm64.zip) · [Install and verify](release/README.md) · [Take the tour](Getting%20Started.md) · [Read the evidence](WHY.md) · [How Keel and IPC work](ARCHITECTURE.md)

**Seven units at six each cost 42. While your colleague works offline, you raise the price to eight. Should their answer still be accepted?**

Cadet is an early operating system experiment. It lets people work on separate copies and asks what changed when they bring the results back. The interesting part is catching an outdated answer even when nobody else edited that answer.

Unzip the download, open **Cadet.app** and click **Guided tour**. Press Return for each step. You'll work on a temporary desktop, change the price, publish just the revised total, restart a live driver and time your own guest. Close the tour window to discard its edits.

![The guided tour with the running clock, simulation, stale driver handle and measured query latency](mac/tour.png)

The app includes the guest, Fennel prompt and starter programs. **The tour runs offline with no additional tools.** Compiling an edited program downloads GNAT on demand. Requires Apple silicon and macOS 15 or newer. This ad hoc signed preview is unnotarized. If blocked by macOS, [build locally](#build-the-mac-app). Use test data and trusted code.

## Move a light without disturbing the original

Choose **Spaces → Raytrace Orbit…**, enter `relit` and click **This Mac**. The desktop saves a scene, forks it, then moves the light in the fork. Eight native SPARK workers paint both views together. [Pair another Mac](linda/README.md#pair-a-worker-station) to use 40.

![Replay of 40 workers publishing the original scene on the left and its fork on the right](mac/orbit.gif)

In the **original desktop**, enter `(c.put :relit :light 6)` and render `relit` again. Compare the shadows. The parent still has light 2 and the previous render remains available offline. [Try a camera change and inspect the result](mac/README.md#raytrace-orbit).

**New in Preview 6.** Try `fourth` instead. Each sphere has its own Space. [Add one to a fork](mac/README.md#raytrace-orbit) and watch the reflections change without compiling anything. Enter `orrery` to see 217 spheres in each panel. The [SPARK raytracer](linda/README.md#how-much-faster) now renders all 256 samples per pixel. The worker guests read the frozen scene directly from the image Station.

**Using two Macs?** Cadet includes the [pairing installer](release/README.md#pair-a-second-mac) and a copy of Cadet Station. The separate Station download is for an already paired worker. The guests encrypt render data and [recover saved tiles](linda/README.md#recover-a-paired-workers-tiles) when both apps reconnect.

## Try a Space in a document window

Choose **Spaces → New quote example**. See which input changed, review the saved Fennel and give it a limited instruction grant. Recompute in a fresh fork and check just the total for publication. [Try a different function](mac/README.md#save-your-own-calculation). [Walk through the document](mac/README.md#edit-a-space-in-a-document-window).

**Have a Fennel Station?** [Connect the downloaded app](mac/README.md#talk-to-a-station) to try UDP between two Keel guests. Setting up the [receiver](net/PAIR.md#keep-a-station-running) is a separate step.

## What is a Space?

Start with a document containing named values. Open **Spaces → timepiece → Open** to see the clock program. Choose **Fork…** to prepare a working copy. Programs, bindings and even live simulation outputs share this vocabulary. You can inspect them from the same prompt.

```fennel
(c.bindings :clock)
(c.get :outputs :simulation)
(c.measure)
```

- **Safety.** Keel is a [small SPARK microkernel](kernel/initial/README.md). The clock, simulation and drivers run in separate guest address spaces with limited CPU grants. The scheduler and storage services run in user space. Fennel runs on your Mac with your account's authority.
- **Evidence.** [Compare plain file replacement and a tracked merge](WHY.md#try-the-same-edit-two-ways). Files also work if the application tracks dependencies. Cadet makes that check part of publishing tracked results.
- **Kernel experiment.** [Fork Keel and switch kernels without restarting the VM](#fork-keel-and-switch-kernels-without-restarting-the-vm). Try a kernel that hangs during boot and watch the guest roll back.
- **Proofs.** The current Apple source build passed 1,306 GNATprove checks. TLA+ and Lean cover specific invariants. [Check what those results mean](VERIFICATION.md#apple-desktop), including the assumptions about hardware, DMA and the remaining C code.
- **Speed.** A warm desktop status query took [105–113 µs at the median](WHY.md#is-it-fast-enough-to-interact-with) across five four-CPU boots on one Apple M5. This measures one round trip. See the [in-guest IPC measurements](mac/IPC.md) for the cost of actor switches and lock contention.

## What to try next

[Make a clock run backwards](Getting%20Started.md#4-make-a-clock-run-backwards) · [Keep an edited clock across boots](mac/README.md#keep-an-edited-clock-across-boots) · [Restart the console driver](mac/README.md#when-a-driver-dies) · [Send UDP to a Station](mac/README.md#talk-to-a-station)

[Review the kernel boundary](REVIEW.md) · [Create and fund an actor](BUDGETS.md) · [Trace the source](kernel/README.md) · [Build the app](#build-the-mac-app)

**[Sell 35 widgets offline and ship them once](warehouse/README.md#follow-one-order-through-the-crashes)** · Reserve 40, lose the sale receipt, reboot, reconnect and let a replacement packer take over. Crash the Station during settlement and after each commit. Both senders recover the same tracking number.

**[Watch a Mandelbrot Space fill in](linda/README.md#live-image-space)** · In the current build, choose **Spaces → Paint Mandelbrot…** for eight local SPARK workers or 40 with a [paired worker Station](linda/README.md#pair-a-worker-station). Drag a rectangle to compute a closer view in a fresh Space. Choose **Worker timeline** to inspect the parallel computation. Apple Virtualization runs every guest. Inspect the same tiles at the Fennel prompt, close the window and catch up. Reopen the image from guest storage or replay a saved `.tiles` document offline.

**[Compute in parallel with Linda](linda/README.md#native-workers-on-two-macs)** · Run SPARK workers on two Keel guests, time their Mandelbrot calculation and kill the remote guest. See who takes the unfinished tile and what happens to its late result. [Run Fennel inside both guests](linda/README.md#forty-workers-and-240-tiles) and compare 40 workers sharing a Space with preassigned work. [Lose a guest halfway through a batch](linda/README.md#losing-a-batch), then [replay the Mandelbrot render](linda/README.md#see-the-mandelbrot). There’s also a [hosted Fennel version](linda/README.md#parallel-workers).

**[Pack widgets with Linda](linda/README.md)** · Ask for any matching pick ticket and let two workers compete for it. Try the Fennel demo or [kill a packer and hand its ticket to another worker](linda/README.md#recover-a-pick-ticket) with three local Keel guests. Then [crash the shipping service before it replies](linda/README.md#ship-once-after-a-crash) and recover the original tracking number.

## Which system am I running?

For the download, follow [the Mac guide](mac/README.md). The commands below are for developers working from the `keel-spark` source directory. Type forms in parentheses at the Fennel prompt. See [setup](#reproduce-on-apple-silicon) for the build tools and [the REPL guide](spaces/REPL.md#where-is-my-space) for which launches use your saved data.

| Session and command | What runs there |
|---|---|
| [Hosted REPL](spaces/REPL.md) · `./spaces/repl.sh --demo` | Fennel and [Spaces](spaces/SPACES.md) run on the Mac. The demo creates a temporary `:trial` fork and a `:worker`. No VM starts. |
| [Kernel handoff](mac/WARM.md) · `./fnl mac/warm.fnl 4 --interactive` | One test VM, a dedicated Fennel prompt and a separate hosted collection of kernel Spaces. Run `./mac/warm-build.sh` first after building the Mac app. |
| [Cadet for Mac](mac/README.md) · `open build/mac/Cadet.app` | AppKit and hosted Fennel. One four-CPU Keel guest by default, persistent guest Spaces and sponsor ledger, up to three drawings. Local vsock and optional UDP with `--station HOST`. The optional `--studio` painter still boots once per drawing. |
| [Optional networked desktop](display/README.md) · `./display/terminal.sh --live` | The Mac hosts the shell and [compiler](spaces/compiler.lua). Separate guest actors own the [programs and namespaces](display/README.md#where-does-my-program-live) and [ledger](display/README.md#who-pays-the-bookkeeper). The guest reads `:desktop-boot` and [loads the installed programs](display/initial/space_loader.adb) before the prompt opens. The [initial SPARK actor](net/initial/network_start.adb) sets up the device, starts a scheduler per CPU and a serial actor, then waits. Network actors, drawing programs, the [compositor](display/live/compositor.adb) and the [work queues](display/initial/work_queues.ads) run in guest user mode. |
| [Standalone Keel](kernel/initial/README.md) · `./fnl native/initial/run.fnl hvf --schedule` | A small first program creates a scheduler and a worker. It delegates permission to run the worker without granting access to its private memory. Build with `./native/build.sh --initial`. |
| [Guest formulas](formula/LIVE.md) · `(c.connect :hvf)` | A fixed four-CPU guest runs a Fennel computation on a snapshot of a hosted fork. |
| [Standalone UDP](net/STACK.md#run-the-stack-on-the-desktop-kernel) · `(c.connect :hvf :network)` | From the plain REPL, start the same guest image with just the network services. Build with `./net/initial/build.sh`. |
| [Clerks and UDP](LOADER.md) · `(c.connect :hvf :native)` | One guest runs [clerks](native/clerk.c), [supervisors](native/router.c) and [network actors](net/STACK.md) with the older [privileged C dispatcher](kernel/dispatch.c) and [user-mode scheduler](native/scheduler.c). |
| [Program disk](disk/README.md) or [guest SQLite](sql/README.md) · `(c.disk.open :hvf)` or `(c.sql.open :hvf)` | Separate guests use the older kernel and VirtIO block storage. The SQL profile runs its own [SQLite engines](sql/engine.c) and [bookkeeper](sql/book.c). Opening it does not move the desktop's saved Spaces into the guest. |

The [one-CPU budget probe](PROBE.md) in [src/keel.adb](src/keel.adb) and the other [experiments](#experiment-index) have their own boot paths. See [Cadet design principles](CADET.md), [language choices](LANGUAGE.md) and [verification scope](VERIFICATION.md).

### Fork Keel and switch kernels without restarting the VM

What if the program you want to experiment with is the kernel itself? In this **source-only experiment**, a Space holds Keel’s architecture, board and executable. Fork it, change the executable in your copy and boot it inside the running VM. The original stays available for recovery.

After [building the Mac app](#build-the-mac-app), run these commands in Terminal. The experiment has its own prompt and disposable disks. Your desktop Spaces stay untouched.

```sh
./mac/warm-build.sh
./fnl mac/warm.fnl 4 --interactive
```

At the Fennel prompt, give your fork the performance-optimized build from `:next`. Use a fresh fork name the first time. The collection persists between runs.

```fennel
(c.status)
(c.fork :keel :mine)
(c.put :mine :elf-aarch64 (c.get :next :elf-aarch64))
(c.upgrade :mine)
(c.status)
```

Look for `:space "mine"` and `:image "next"`. The VM process ID stays the same while the boot epoch increases. Now try two deliberately broken kernels.

```fennel
(c.upgrade :stuck)
(c.upgrade :fault)
(c.status)
(c.rollback)
```

The stuck kernel misses a 250 ms deadline. The other faults during boot. In both cases the guest automatically retries the last working image, so you should still be running `:mine`. The final `(c.rollback)` switches back to `:keel`. Press Ctrl-D to exit.

**The VM stays up. Guest actors start fresh.** This test stages four trusted images at VM launch. Recovery depends on the timer and a reserved page surviving until the new kernel reaches its user-mode health check. The Preview 6 desktop cannot yet carry running applications across a kernel switch. See [how the handoff works and what we measured](mac/WARM.md) and [what the proofs cover](VERIFICATION.md#warm-kernel-handoff).

### Watch two CPUs race for one worker

After [toolchain setup](#reproduce-on-apple-silicon), run this headless test. Use `tcg` instead of `hvf` for emulation.

```sh
./display/live-build.sh
./fnl display/check-initial.fnl --outage hvf --cpus 10
```

The [test guest](display/initial/outage.adb) parks CPU 1 after a worker yields and exhausts the scheduler on CPU 0. Two other schedulers see the same queued continuation. Expect at least one losing claim, seven more worker turns, the result 42 and one refund. The winner can vary. [How stealing works](kernel/initial/README.md#can-work-continue-without-cpu-0) explains why queued work can continue while new desktop input and pictures wait for CPU 0.

## Try Cadet

For a hosted session on the Mac, run `./policy/host.sh` once, then `./spaces/repl.sh --demo`. Follow [Why work in a Space?](spaces/SPACES.md) to fork a quote and publish selected changes. Omit `--demo` to use your saved collection.

The prompt acts as `:user`. Start with `(c.station)`. Here `c` is short for `cadet`. The `:source` field tells you whether the overview came from the host or a running guest client. [Explore what a worker can see](spaces/REPL.md#what-can-i-see) and try `(cadet.describe :driver)` in the SQL guest. Inspect `(cadet.resolve :user :work)` to see the actual Space behind a [local name](spaces/REPL.md#what-are-the-real-names). Use `(cadet.resolve :user :ledger)` to see which ledger receives deposits. Inspect `(c.show :ledger)` and [reuse a deposit name safely](BUDGETS.md#reuse-a-deposit-name). [Give a native clerk permission to spend](BUDGETS.md#give-a-clerk-spending-rights) without letting it create credit or inspect the balance.

## Choose a CPU count

The Mac desktop defaults to **4 vCPUs** and accepts **4–16**. The Mandelbrot worker guests use 10 here and 34 on the optional peer. The networked desktop and native REPL guests default to four and accept **4–36**. All counts are subject to host support. Set `CADET_CPUS=10` before a command to change its default. An explicit count wins. The standalone `native/initial/run.fnl` and `display/check-initial.fnl --outage` tests use `--cpus` and default to four independently of that variable. No kernel rebuild is needed.

| Session | Example |
|---|---|
| Installed Mac app | `CADET_CPUS=10 /Applications/Cadet.app/Contents/MacOS/Cadet` |
| Optional networked desktop | `./display/terminal.sh --live --cpus 10` |
| REPL and native demos | `CADET_CPUS=10 ./spaces/repl.sh --fresh native/eight.fnl` |
| SPARK kernel with network actors | `(c.connect :hvf :network 10)` |
| Native clerks and network actors | `(cadet.connect :hvf :native 10)` |
| Program disk or SQL | `(cadet.disk.open :hvf 10)` or `(cadet.sql.open :hvf 10)` |
| Network peer | `CADET_CPUS=10 build/net/peer hvf sleep` |
| [Two UDP guests](net/PAIR.md) | `./fnl net/duet.fnl --cpus 10 --peer-cpus 6` |

`(cadet.cpus)` tells you the launch default. Read `:cpus` on the boot reply or `(cadet.display)` for the actual online count. Close a guest before resizing it. The program disk and SQL examples boot separate guests with the older clerk kernel.

The desktop has three client channels plus the compositor at every CPU count. The clerk and network guest has eight clerk slots, ten loaded scheduler programs plus one replacement slot, and four actors in the network stack. The [older Lua guest](formula/LIVE.md) without `:native`, fixed-role experiments and the no-NIC race and CPU-loss fixtures still use four CPUs. The one-shot Apple Virtualization painter uses one. Their boot code and tests rely on those roles.

## Edit a program on a native disk

Run `./disk/build.sh`, then `./spaces/repl.sh --fresh`. [Grant the editor a fork](disk/README.md), change the program and reopen it after a guest reboot. The storage service checks publication rights. The Mac still hosts the CPU ledger.

## Run SQLite inside Keel

Build with `./sql/build.sh` and [send SQL from Fennel](sql/README.md). Separate SQLite actors store application data and [guest CPU accounts](sql/README.md#who-pays-for-the-first-lookup) on a dedicated VirtIO disk. Run `./fnl sql/reboot.fnl hvf` to crash disposable guests before and after commit and check recovery.

## Draw on Keel

Use the [app guide](mac/README.md) to edit a clock in the compiler Space, give it a surface and keep it across reboots. For a separate single-frame painter, try [Studio](mac/README.md#optional-single-frame-studio).

## Try native networking

For the Apple Virtualization app, [attach the desktop to an existing Station](mac/README.md#talk-to-a-station). For the optional graphical setup, follow the [networked desktop instructions](display/README.md). For a headless test, the [network profile](net/STACK.md#run-the-stack-on-the-desktop-kernel) boots the same kernel from a plain REPL. The guest replies `HELLO, KEEL!` on a private Ethernet link.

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

The guest replies `HELLO, KEEL!` on a private Ethernet link. The [sleep test](net/STACK.md#what-wakes-a-quiet-guest) checks that every online CPU can wait without an alarm, wakes them with serial and Ethernet input separately, and shows who pays for an unbound port and a valid request. Use port 7000 for echo or run `build/net/peer hvf stack` to see ARP, ping, UDP and four CPU receipts. Run `./fnl net/bench.fnl hvf 8` to [compare untimed waits against three timer controls](net/STACK.md#measure-a-remote-wakeup). The [earlier two-actor guest](net/README.md) explores lending a packet page.

Try [exhausting the shared dispatch allowance](BUDGETS.md#try-recovery-at-the-repl) with `./spaces/repl.sh --fresh native/system.fnl`. Each CPU can sleep through unused periods. A separate recovery reserve pays for an early refill when work is waiting.

## Two guests over UDP

After `./net/initial/build.sh`, run `./fnl net/duet.fnl --initial --cpus 10 --peer-cpus 4 --drop` for two local guests on the SPARK kernel. Refueling the receiver completes a pending packet. Deliberately dropping a later packet leaves the caller waiting.

For the mixed guest, run `./fnl net/duet.fnl --drop` after `./native/build.sh`. To include shared dispatch exhaustion on a second Apple Silicon Mac with existing SSH access, run

```sh
./fnl net/duet.fnl stud1.local --portable --cpus 10 --peer-cpus 36 --system --pause --drop
```

[Follow the two-guest experiment](net/PAIR.md). Both guests build and validate their own UDP packets. The receiver first exhausts shared dispatch credit. The REPL restores it before the automatic deadline. The application then runs out of its own credit. Press Return to refuel it, collect the original reply and compare that delay with a deliberate packet loss. The harness uses temporary collections and a direct UDP link on the test network.

An optional [graphical monitor](net/PAIR.md) shows the two guests’ receipts. Both guests use [SPARK to validate incoming UDP datagrams](LANGUAGE.md#why-is-some-networking-in-c).

## Reproduce on Apple silicon

Start in Terminal on an Apple silicon Mac. Install [Apple’s Command Line Tools](https://developer.apple.com/documentation/xcode/installing-the-command-line-tools/) with `xcode-select --install` if needed. Wait for installation to finish. The first build downloads dependencies.

```sh
git clone --branch codex/keel https://github.com/Leimy/Cadet.git keel-spark
cd keel-spark
```

Already cloned? Run the following commands from the directory containing `tools.sh`.

### Run a first test

Run `./fnl host/check.fnl` to check the [Fennel test runner](host/README.md) without booting a guest. The first run builds the runner using the pinned Lua and Fennel versions. No global language installation is needed. Host tests have the same permissions as your shell.

### Try Spaces without GNAT

This optional hosted demo builds Lua and prepares Fennel. It starts with a disposable quote already calculated. The [app walkthrough](Getting%20Started.md) creates the quote from scratch.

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

The build also produces `build/mac/Cadet Station.app` and `Cadet-Station-arm64.zip`. [Pair the worker once](linda/README.md#pair-a-worker-station), then launch it like any other app. It needs no SSH session, host interpreter or login service. Use matching builds on trusted Macs. For **Both Macs**, the guests authenticate each other using [guest-generated identity Spaces](linda/README.md#the-identity-space) and encrypt the Space requests, tiles and receipts. Job control and timing remain visible. [What survives a reboot](linda/README.md#encrypted-guest-traffic).

The first source build downloads [Monocypher 4.0.3](https://monocypher.org/download/) and checks the pinned SHA-512 digest. Both apps include the compiled guest transports and license.

See [the app guide](mac/README.md) for a clock you can edit and keep across boots. The app runs without the build tools. Its first request to compile a program fetches the pinned cross compiler.

### Build the live desktop

For the native app use [Build the Mac app](#build-the-mac-app). If you want a networked desktop, follow the [optional board setup](display/README.md#build-and-check). The two configurations keep separate guest disks.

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
