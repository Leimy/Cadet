# Cadet Terminal preview

For the current Mac app, see [Install Cadet](https://github.com/Leimy/Cadet/blob/codex/keel/release/README.md).

Developer preview for macOS 15 or newer on an Apple silicon Mac. The executables have local ad hoc signatures. This preview is not Apple Developer ID signed or notarized. If macOS blocks it, use the [source build](https://github.com/Leimy/Cadet#reproduce-on-apple-silicon).

## Try Spaces in Terminal

Open Terminal in the extracted Cadet folder and run `./cadet --demo`. At the Fennel prompt try `(c.show :trial)`. See [Getting Started](../Getting%20Started.md) for the experiments. Ctrl-D exits. For a saved hosted session use `./cadet --repl`. These two modes need no compiler, Python or QEMU.

## Boot Keel in Drawterm

The desktop uses the bundled Fennel runner, macOS SQLite and `qemu-system-aarch64` from your PATH. If needed, install QEMU with [Homebrew](https://brew.sh/) using `brew install qemu`. The Cocoa Drawterm fork and guest programs are included.

```sh
./cadet --desk practice
```

Look for the local clock, simulation and Fennel prompt. Try `(c.boot)`. Close with Ctrl-D at an empty prompt. Run the same command to return. Use `./cadet --fresh` for a disposable session, or `./cadet --cpus 10` for a ten-CPU default desktop. The default is four. This bundle targets the local desktop and hosted shell. Separate experimental guests, remote Station tooling and proof tools require the source checkout.

Your saved Spaces live under `~/Library/Application Support/Cadet/`. The default desktop uses `.cadet-live`, named desks use `.cadet-desktops/NAME` and the hosted shell uses `.cadet`. Close the desktop before backing up the whole folder. Replacing the extracted software leaves this data alone. Reuse a desk only with compatible versions of the guest programs installed on its disks.

## Compile only when you want to

Reading, editing and running installed programs work offline. The first native build, such as `(c.build :reverse)` in the tutorial, downloads the [AArch64 ELF GNAT 16.1.0 compiler](https://github.com/alire-project/GNAT-FSF-builds/releases/tag/gnat-16.1.0-1) and [AdaCore System declaration](https://github.com/AdaCore/bb-runtimes/blob/854b50ec30e7abb1874e56e0a1c5b32b76d40137/src/system/system-xi-arm.ads). Allow about 128 MB of downloads. Cadet verifies SHA-256 digests and caches them under `~/Library/Caches/Cadet/`. For a progress log or to prepare for offline use, run `./cadet --compiler` in Terminal. No system compiler installation is needed.

The Fennel prompt and compiler run on your Mac with your account's permissions. Use trusted code. The Keel guest runs the drawing actors.

## Included software

[Cadet source](https://github.com/Leimy/Cadet) · [Drawterm fork](https://github.com/Leimy/drawterm/commit/d874889eb3b438c2f31e91915cf5e4d0a1763c1f) · Lua 5.4.8 · Fennel 1.5.3 · SQLite 3.55.0 (public domain) · LLVM compiler-rt 21.1.8. See the Notices folder for third-party license texts. QEMU and GNAT are separate downloads.
