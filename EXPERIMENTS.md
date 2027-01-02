# Cadet experiments

[Start with the Mac app](README.md) · [Launch options](#which-system-am-i-running) · [CPU counts](#choose-a-cpu-count) · [Kernel experiments](#kernel-and-runtime) · [Build tools](#source-build-notes)

## Pick a question

| What would you like to try? | Where to start |
|---|---|
| Can I fork the prompt itself? | [Save a Fennel function, reboot and try a stale merge](README.md#fork-a-fennel-environment-in-the-guest). |
| Can I change a program without replacing the original? | [Run a clock backwards](Getting%20Started.md#4-make-a-clock-run-backwards) or [keep an edited clock across boots](mac/README.md#keep-an-edited-clock-across-boots). |
| Can I see who did the work? | [Zoom into Mandelbrot](mac/README.md#watch-a-mandelbrot-space) and open **Worker timeline**. [Pair a Station](linda/README.md#pair-a-worker-station) to go from eight workers to 40. |
| Can workers recover a partial image? | [Lose a guest mid-batch](linda/README.md#losing-a-batch), [recover saved tiles](linda/README.md#recover-a-paired-workers-tiles) or [compare rendering times](linda/README.md#how-much-faster). |
| Can one Mac keep working while the other upgrades Keel? | [Keep a parent Space live during a Station upgrade](linda/README.md#upgrade-one-worker-station). |
| Can I sell offline and ship once? | [Reserve 40 widgets and sell 35](warehouse/README.md#follow-one-order-through-the-crashes). [Replace a packer](linda/README.md#recover-a-pick-ticket) and [recover a lost shipping receipt](linda/README.md#ship-once-after-a-crash). |
| Who can spend my CPU time? | [Give a clerk spending rights](BUDGETS.md#give-a-clerk-spending-rights) and [reuse a deposit name](BUDGETS.md#reuse-a-deposit-name). |
| Can the system survive a restart? | [Restart the console driver](mac/README.md#when-a-driver-dies) or [replace Keel in the same VM](mac/WARM.md). |

## Which system am I running?

Run shell commands from the source checkout. Enter parenthesized expressions at the Fennel prompt. Each guide lists its build steps. [Where is my Space?](spaces/REPL.md#where-is-my-space) explains which data each launch uses.

| Session | Launch | What runs |
|---|---|---|
| [Mac app](mac/README.md) | `open build/mac/Cadet.app` | Persistent guest Fennel on the regular desktop. Select **Mac tools** for hosted commands. [Studio](mac/README.md#optional-single-frame-studio) is a separate one-frame painter. |
| [Guest Fennel and HTTP](net/web/README.md) | `./net/web/serve` | Source build. A separate Apple guest saves named functions and a site in `.cadet/website.raw`. Use `--scratch` for a disposable disk. |
| [Hosted demo](spaces/REPL.md) | `./spaces/repl.sh --demo` | A disposable quote on the Mac. No VM or GNAT required. |
| [Live kernel upgrade](mac/WARM.md) | `./mac/kernel-lab.sh` | Temporary local desktop, guest kernel Spaces and the same hosted Fennel session across upgrades. |
| [Staged handoff test](mac/WARM.md#original-staged-test) | `./fnl mac/warm.fnl 4 --interactive` | A test VM with its own prompt and hosted kernel Spaces. |
| [Standalone Keel](kernel/initial/README.md) | `./fnl native/initial/run.fnl hvf --schedule` | An initial actor gives a scheduler permission to run a worker. |
| [Networked desktop](display/README.md) | `./display/terminal.sh --live` | A separate desktop disk with guest [programs](display/README.md#where-does-my-program-live) and [ledger](display/README.md#who-pays-the-bookkeeper). |
| [UDP on the desktop kernel](net/STACK.md#run-the-stack-on-the-desktop-kernel) | `(c.connect :hvf :network)` | Headless network services. |
| [Guest formulas](formula/LIVE.md) | `(c.connect :hvf)` | A four-CPU guest computes on a snapshot of a hosted fork. |
| [Clerks and UDP](LOADER.md) | `(c.connect :hvf :native)` | [Clerks](native/clerk.c), [supervisors](native/router.c) and a [scheduler](native/scheduler.c) on the older [C dispatcher](kernel/dispatch.c). |
| [Program disk](disk/README.md) | `(c.disk.open :hvf)` | An editor can change a fork and reopen it after reboot. The older kernel uses a hosted ledger. |
| [Guest SQLite](sql/README.md) | `(c.sql.open :hvf)` | A separate disk and older kernel with guest [SQLite](sql/engine.c) and [bookkeeper](sql/book.c). |

## Choose a CPU count

The Mac desktop defaults to **4 vCPUs** and accepts **4–16**. The Mandelbrot worker guests use 10 here and 34 on the optional peer. The networked desktop and native REPL guests default to four and accept **4–36**. All counts are subject to host support. Set `CADET_CPUS=10` before a command to change its default. An explicit count wins. The standalone `native/initial/run.fnl` and `display/check-initial.fnl --outage` tests use `--cpus` and default to four independently of that variable. No kernel rebuild is needed.

| Session | Example |
|---|---|
| Installed Mac app | `CADET_CPUS=10 /Applications/Cadet.app/Contents/MacOS/Cadet` |
| Guest Fennel and HTTP | `./net/web/serve 18080 10` (port then CPU count, defaults to 18080 and 4, accepts 4–16 vCPUs) |
| Optional networked desktop | `./display/terminal.sh --live --cpus 10` |
| REPL and native demos | `CADET_CPUS=10 ./spaces/repl.sh --fresh native/eight.fnl` |
| SPARK kernel with network actors | `(c.connect :hvf :network 10)` |
| Native clerks and network actors | `(cadet.connect :hvf :native 10)` |
| Program disk or SQL | `(cadet.disk.open :hvf 10)` or `(cadet.sql.open :hvf 10)` |
| Network peer | `CADET_CPUS=10 build/net/peer hvf sleep` |
| [Two UDP guests](net/PAIR.md) | `./fnl net/duet.fnl --cpus 10 --peer-cpus 6` |

`(cadet.cpus)` tells you the launch default. Read `:cpus` on the boot reply or `(cadet.display)` for the actual online count. Close a guest before resizing it. The program disk and SQL examples boot separate guests with the older clerk kernel.

The desktop has three client channels plus the compositor at every CPU count. The clerk and network guest has eight clerk slots, ten loaded scheduler programs plus one replacement slot, and four actors in the network stack. The [older Lua guest](formula/LIVE.md) without `:native`, fixed-role experiments and the no-NIC race and CPU-loss fixtures still use four CPUs. The one-shot Apple Virtualization painter uses one. Their boot code and tests rely on those roles.

## Networking and parallel work

- [Publish a site while clients are connected](net/web/README.md). Fork the guest Fennel environment, edit `:heading`, reboot into the fork and publish from the restored function. Six SPARK actors run networking and storage alongside the Lua/Fennel actor.
- [Send UDP from the Mac app](mac/README.md#talk-to-a-station) to a [Fennel Station](net/PAIR.md#keep-a-station-running). This receiver is separate from the rendering worker in Cadet Station.app.
- [Send a packet on a private link](net/STACK.md#run-the-stack-on-the-desktop-kernel), [refuel the receiver](net/STACK.md#run-out-of-credit-and-resume-a-packet) or [connect two guests](net/PAIR.md#try-it). [Compare a late reply with packet loss](net/PAIR.md#read-the-result).
- [Measure idle wakeups](net/STACK.md#measure-a-remote-wakeup), [exhaust the dispatch allowance](BUDGETS.md#try-recovery-at-the-repl) or [lend a packet page](net/README.md).
- [Try Linda in Fennel](linda/README.md#parallel-workers), [run native workers on two Macs](linda/README.md#native-workers-on-two-macs) or [measure 40 workers on 240 tiles](linda/README.md#forty-workers-and-240-tiles).

## Kernel and runtime

[Keel source map](kernel/README.md) · [Design principles](CADET.md) · [Language choices](LANGUAGE.md) · [Proofs and limits](VERIFICATION.md)

### Watch two CPUs race for one worker

After [toolchain setup](README.md#reproduce-on-apple-silicon), run this headless test. Use `tcg` instead of `hvf` for emulation.

```sh
./display/live-build.sh
./fnl display/check-initial.fnl --outage hvf --cpus 10
```

The [test guest](display/initial/outage.adb) parks CPU 1 after a worker yields and exhausts the scheduler on CPU 0. Two other schedulers see the same queued continuation. Expect at least one losing claim, seven more worker turns, the result 42 and one refund. The winner can vary. [How stealing works](kernel/initial/README.md#can-work-continue-without-cpu-0) explains why queued work can continue while new desktop input and pictures wait for CPU 0.

The guides below document independent programs and measurements. Their fixed CPU counts, grant sizes and call numbers apply to that experiment. Links into `build/` point to local reports and images produced by the corresponding checks. A fresh checkout has no generated reports.

### IPC and address spaces

- [Seal a buffer, share it and edit a fork](mac/IPC.md#seal-share-and-fork-a-buffer) with up to nine simultaneous readers.
- [Seal a fork and reclaim pages](mac/IPC.md#seal-a-fork-and-reclaim-pages) while another CPU reads a closed ancestor.
- [Merge two forks without copying payload pages](mac/IPC.md#merge-two-forks-without-copying-payload-pages), even when two actors edited different words on the same page.
- [Build deep merge trees and compact mixed pages](mac/IPC.md#deep-merges-and-automatic-compaction). Compare attaching a fresh actor with [reusing a reader](mac/IPC.md#how-expensive-is-an-actor-on-a-space).
- [Measure IPC on Apple silicon](mac/IPC.md). Compare address-space switches, TLB retention and lock contention.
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

## Source build notes

Start with the [Mac build](README.md#reproduce-on-apple-silicon). For a quick [Fennel check](host/README.md) without a guest, run `./fnl host/check.fnl`. The first run builds the local runner.

The build also produces `build/mac/Cadet Station.app` and `Cadet-Station-arm64.zip`. [Pair the worker once](linda/README.md#pair-a-worker-station), then launch it like any other app. It needs no SSH session, host interpreter or login service. Use matching builds on trusted Macs. For **Both Macs**, the guests authenticate each other using [guest-generated identity Spaces](linda/README.md#the-identity-space) and encrypt the Space requests, tiles and receipts. Job control and timing remain visible. [What survives a reboot](linda/README.md#encrypted-guest-traffic).

The first source build downloads [Monocypher 4.0.3](https://monocypher.org/download/) and checks the pinned SHA-512 digest. Both apps include the compiled guest transports and license.

### Where GNAT comes from

[`tools.sh`](tools.sh) downloads **prebuilt binaries** from [Alire’s GNAT FSF release](https://github.com/alire-project/GNAT-FSF-builds/releases/tag/gnat-16.1.0-1). It checks SHA-256 digests and unpacks them under `.tools/`. The build scripts find them there. You can leave your system compiler and shell profile alone.

| Binary | Job |
|---|---|
| [GNAT 16.1.0 for macOS arm64](https://github.com/alire-project/GNAT-FSF-builds/releases/download/gnat-16.1.0-1/gnat-aarch64-darwin-16.1.0-1.tar.gz) | Compiles the Ada parts of the Mac storage helper. |
| [GNAT 16.1.0 for AArch64 ELF](https://github.com/alire-project/GNAT-FSF-builds/releases/download/gnat-16.1.0-1/gnat-aarch64-elf-darwin-aarch64-16.1.0-1.tar.gz) | Runs on the Mac and builds Keel and guest programs, including edits sent to the compiler Space. |

The script also fetches GNATprove 16.1.0, GPRbuild 26 and the pinned [bare-metal System declaration](https://github.com/AdaCore/bb-runtimes/blob/854b50ec30e7abb1874e56e0a1c5b32b76d40137/src/system/system-xi-arm.ads). Allow about 600 MB of downloads for the four archives and 2.3 GB on disk for the tool cache. To share a cache across checkouts, export `KEEL_TOOLS` as an absolute directory before running the setup, build and launch commands.

See the [original probe notes](PROBE.md) for the minimal Ada runtime and register restrictions.

### Clerk and networking tests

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

See the [clerk walkthrough](LOADER.md#choose-code-data-and-settings) for an interactive setup. The tests use disposable collections. Follow [work stealing](LOADER.md#work-stealing), [recovery after CPU loss](LOADER.md#recovering-a-running-clerk), [scheduler failover](LOADER.md#give-each-decision-a-deadline) or [parallel clerks](LOADER.md#run-two-clerks-concurrently) to interpret the results.

The build [checks the native link map](kernel/check-layout.sh). For the desktop and `:network` kernel, run `./kernel/initial/prove.sh` and [the model suite](VERIFICATION.md). Run `./prove.sh` separately for the original SPARK model. See [the probe notes](PROBE.md) for the one-CPU build, proof and timings.

### Generated files

Run `./clean.sh` to preview disposable test directories. Stop tests before using `./clean.sh --apply`. It targets named scratch directories under `build/` and leaves saved Spaces, interactive demo and fresh collections, tools, built images and proof reports in place.
