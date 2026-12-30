# Cadet for Apple silicon

Cadet is an experimental operating system. Make a working copy, called a **fork**, and try changes while others keep editing the original. When you publish a calculation, Cadet checks whether the inputs it tracked have changed. You can fork a price list, a desktop startup plan or even [the kernel](#fork-keel-and-switch-kernels-without-restarting-the-vm).

**[Download Cadet.app · Preview 6](https://github.com/Leimy/Cadet/releases/download/v0.1.0-alpha.6/Cadet-arm64.zip)** · [Install and verify](release/README.md) · [Build from source](#reproduce-on-apple-silicon)

Requires Apple silicon and macOS 15 or later. The preview is signed ad hoc and unnotarized. If macOS blocks it, build locally. Use test data and trusted code. The Fennel prompt runs with your Mac account’s privileges.

## Try it offline

1. Unzip and open **Cadet.app**. Click **Guided tour** and press Return for each step. The tour needs no extra tools. Closing its window discards the tour’s edits. [See the tour](mac/tour.png).
2. Watch a clerk quote **42** for seven hours at six per hour. Raise the rate to eight. Nobody touched the total, but Cadet refuses to publish it because the clerk read the old rate.
3. Recompute and publish **56**. Leave the clerk’s private note behind.

That price list is a **Space**, a collection of named values with versions. The same idea works for pictures. On the regular desktop choose **Spaces → Raytrace Orbit…**, enter `relit` and click **This Mac**. Eight workers render the original and a fork with the light moved. Local rendering requires support for a 10-CPU guest.

![Replay of 40 workers publishing the original scene on the left and its fork on the right](mac/orbit.gif)

[**Get started with Fennel**](Getting%20Started.md) · [Use a document window](mac/README.md#edit-a-space-in-a-document-window) · [Compare Spaces with files](WHY.md)

For 40 workers, [pair a second Mac](release/README.md#pair-a-second-mac) using the installer in Cadet.app. The [Station download](https://github.com/Leimy/Cadet/releases/download/v0.1.0-alpha.6/Cadet-Station-arm64.zip) updates an already paired worker.

## Inside Keel

[Keel](ARCHITECTURE.md) is a small SPARK microkernel with AArch64 assembly at the machine boundary. It isolates actors, checks capabilities, delivers events and enforces CPU budgets. Drivers, scheduling policy and storage run in user space.

- **What’s been checked?** [Verification](VERIFICATION.md#apple-desktop) explains the 1,306 GNATprove checks on the Apple build, the TLA+ models, Lean proofs and remaining assumptions.
- **How fast is it?** A [desktop status query](WHY.md#is-it-fast-enough-to-interact-with) took 105–113 µs at the median across five four-CPU boots on one M5. Try `(c.measure)` on your Mac. [Guest IPC benchmarks](mac/IPC.md) measure actor communication separately.

## Reproduce on Apple silicon

### Build the Mac app

Install [Apple’s Command Line Tools](https://developer.apple.com/documentation/xcode/installing-the-command-line-tools/) with `xcode-select --install` if needed. In Terminal, start here or skip the first two lines in an existing checkout.

```sh
git clone --branch codex/keel https://github.com/Leimy/Cadet.git keel-spark
cd keel-spark
./tools.sh
./mac/build.sh
open build/mac/Cadet.app
```

### Where GNAT comes from

[`tools.sh`](tools.sh) verifies and installs [Alire’s prebuilt GNAT 16.1.0 toolchains](https://github.com/alire-project/GNAT-FSF-builds/releases/tag/gnat-16.1.0-1) under `.tools/`. Allow about 600 MB of downloads and 2.3 GB for the [tool cache](EXPERIMENTS.md#where-gnat-comes-from). The **downloaded app** fetches GNAT only when you [compile an edited program](Getting%20Started.md#4-make-a-clock-run-backwards).

### Choose a CPU count

The desktop starts with four virtual CPUs. To try six, quit and run `CADET_CPUS=6 build/mac/Cadet.app/Contents/MacOS/Cadet`. The desktop accepts 4–16 within your Mac’s limit. [Other profiles and limits](EXPERIMENTS.md#choose-a-cpu-count).

## Fork Keel and switch kernels without restarting the VM

This **source-only** experiment runs in its own VM after the Mac build. Your desktop stays untouched.

```sh
./mac/warm-build.sh
./fnl mac/warm.fnl 4 --interactive
```

At its Fennel prompt, fork Keel and select the optimized image. Use a fresh fork name on repeat runs.

```fennel
(c.status)
(c.fork :keel :mine)
(c.put :mine :elf-aarch64 (c.get :next :elf-aarch64))
(c.upgrade :mine)
(c.status)
```

The VM process ID stays the same. The boot epoch advances. Try a kernel that hangs during boot, then one that faults.

```fennel
(c.upgrade :stuck)
(c.upgrade :fault)
(c.status)
(c.rollback)
```

After the 250 ms timeout and again after the fault, expect `:space "mine"` and `:image "next"`. The final rollback restores `:keel`. Press Ctrl-D to exit.

**Guest actors start fresh.** This test stages four trusted images and relies on a working timer and recovery page. [Handoff and limits](mac/WARM.md) · [Proof scope](VERIFICATION.md#warm-kernel-handoff)

## Experiment index

[Browse experiments and launch commands](EXPERIMENTS.md) · [Mac desktop guide](mac/README.md) · [Fennel reference](spaces/REPL.md#command-reference) · [Create and fund an actor](REVIEW.md#create-an-actor-and-give-it-something-to-do) · [Kernel source map](kernel/README.md)
