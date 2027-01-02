# Cadet for Apple silicon

Cadet is an experimental operating system. Make a working copy, called a **fork**, and try changes while others keep editing the original. When you publish a calculation, Cadet checks whether the inputs it tracked have changed. You can fork a price list, a desktop startup plan or even [the kernel](#fork-keel-and-switch-kernels-without-restarting-the-vm).

**[Download Cadet.app · Preview 6](https://github.com/Leimy/Cadet/releases/download/v0.1.0-alpha.6/Cadet-arm64.zip)** · [Install and verify](release/README.md) · [Build from source](#reproduce-on-apple-silicon)

Requires Apple silicon and macOS 15 or later. The preview is signed ad hoc and unnotarized. If macOS blocks it, build locally. Use test data and trusted code. Preview 6 runs Fennel as your Mac user. The current source build opens a [guest Fennel prompt](#fork-a-fennel-environment-in-the-guest) on the regular desktop. Select **Mac tools** for the hosted commands.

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

- **What’s been checked?** [Verification](VERIFICATION.md#apple-desktop) covers the selected Apple build units, TLA+ models, Lean proofs and remaining assumptions.
- **How fast is it?** A [desktop status query](WHY.md#is-it-fast-enough-to-interact-with) took 105–113 µs at the median across five four-CPU boots on one M5. Try `(c.measure)` in **Mac tools**. [Guest IPC benchmarks](mac/IPC.md) measure actor communication separately.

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

## Fork a Fennel environment in the guest

Open the [source-built app](#build-the-mac-app). Leave **Keel guest** selected. Enter `(c.display)` twice to see the frame count in the VM running the clock. Then try this on a fresh desktop, one line at a time.

```fennel
(fn heading [s] (.. "<h1>" s "</h1>"))
(c.fork :repl :lab)
(c.use :lab)
(fn heading [s] (.. "<h2>" s "</h2>"))
(fn title [s] (heading s))
```

Quit with Command-Q and reopen the same app. The guest remembers which fork you chose.

```fennel
(title 42)                         ; "<h2>42</h2>"
(c.use :repl)
(c.merge :lab [:title])            ; refused, title -> heading
(c.merge :lab [:title :heading])   ; both definitions travel together
(title 42)                         ; now works in :repl
```

The fork changed the helper that `title` calls. Publishing the two together preserves what you tested. [What the desktop saves](mac/README.md#the-guest-prompt) · [Serve a website with the same interpreter in a separate VM](net/web/README.md#fork-the-prompt)

## Fork Keel and switch kernels without restarting the VM

After the [Mac build](#build-the-mac-app), run `./mac/kernel-lab.sh`. This opens a **temporary local desktop**. While the balls are bouncing, build a replacement in another Terminal in the same checkout.

```sh
./mac/warm-build.sh --desktop 5
```

At the desktop prompt, save a value in Fennel and put the new kernel in a fork.

```fennel
(global before (c.display))
(c.fork :keel :mine)
(c.kernel :mine 5)
(c.upgrade :mine)
(= before.pid (. (c.display) :pid))
(c.rollback)
```

Expect `true`. The VM and your REPL session stayed up. Guest actors started fresh. [Try a failed boot and automatic rollback](mac/WARM.md) · [Proof scope](VERIFICATION.md#warm-kernel-handoff)

## Experiment index

[Browse experiments and launch commands](EXPERIMENTS.md) · [Mac desktop guide](mac/README.md) · [Fennel reference](spaces/REPL.md#command-reference) · [Create and fund an actor](REVIEW.md#create-an-actor-and-give-it-something-to-do) · [Kernel source map](kernel/README.md)
