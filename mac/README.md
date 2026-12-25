# Cadet Studio for Apple silicon

Double-click `Cadet.app` on an Apple silicon Mac running macOS 15 or later. The first launch renders Dawn. Pick **Dusk** or **Night** to run the painter again. Click **Guide** for a short experiment, or type one line at a time and press Return. Up and Down recall commands.

```fennel
(c.station)
(c.bindings :artist)
(c.show :painter)
(c.draw :artist :night)
```

The buttons submit the same Fennel calls you can type. The artist reads its program through the `:program` binding and draws to the Space named by `:surface`. Try changing that destination.

```fennel
(c.surface :harbor)
(c.bind :artist :surface :harbor)
(c.draw :artist :dawn)
(c.bind :artist :surface :sky)
```

Studio shows the latest frame and labels it with its destination. It saves the journals, bindings, source text and ELF objects under `~/Library/Application Support/Cadet/Studio/Spaces`. Check with `(c.where)`. The frame itself is transient. Reopening shows the saved bindings and waits for you to choose a palette. The Drawterm desktop and shell collections stay separate.

## Edit a program Space

This example changes the color of the dusk sky. The original `:painter` keeps its own source and executable.

```fennel
(c.fork :painter :coral)
(global body (c.text :coral :source))
(c.text :coral :source (string.gsub body "FF805C" "FC4779"))
(c.build :coral)
(c.reads :coral :elf-aarch64)
(c.bind :artist :program :coral)
(c.draw :artist :dusk)
```

The first build fetches the pinned AArch64 GNAT archive (about 128 MB) and runtime specification with [tools.sh](../tools.sh). The compiler cache lives next to the collection in `Compiler`. On failure, read `(c.text :gnat :diagnostics)`. The previous ELF remains available. Quit, reopen and click **Dusk** to draw the saved version without building. Restore the original with `(c.bind :artist :program :painter)`. If you already have a fork called `:coral`, reuse it or pick a fresh name.

Studio builds a trusted Ada `Scene` package with the [painter interface](../display/scene.ads) and a single read-only segment. Build only code you trust. Fennel, Lua and the compiler have your Mac account's authority. Edited programs do not automatically undergo formal verification.

## Where the VM starts and stops

[AppKit](main.m) runs a separate hosted REPL. The [Studio profile](studio.lua) exposes local Space operations and the compiler. On each draw the hosted shell resolves the current bindings and sends one ELF to [paint](vz.m), the only executable with Apple's virtualization entitlement. It checks the segment layout, installs the code and palette in the fixed guest template, and boots a one-vCPU ARM guest. No host disk or NIC is attached.

This uses the existing [split-root Keel image](../display/map.ld). The [painter](../display/scene.adb) and [surface service](../display/surface.adb) run at EL0 in separate address spaces. The painter has a single IPC selector. The [board mappings](../display/board.adb) grant the PCI and device windows only to the service. The trusted service owns DMA. It sends 240 opaque rows and a flush over VirtIO vsock port 9004. The host checks the rectangles, acknowledges the complete frame and publishes it after the guest stops. A missing binding blocks a new draw. There is no continuous guest between frames.

For the persistent multicore guest, clock, simulation, guest SQLite, sponsors, UDP or Drawterm, use the [live desktop](../display/README.md). Its boot code and drivers target QEMU's virtual board, including a PL011 serial port and SMMU configuration. Apple's board has a different RAM and device layout. Python currently bridges that desktop's terminal, frame handling and control traffic. Studio uses AppKit and Virtualization.framework directly. No QEMU, Python, Drawterm, 9vz or external Lua installation is needed to run Studio.

## Build and test

From the project root with Apple command line tools installed, run the following. The build machine needs the cross compiler to create the bundled guest.

```sh
./tools.sh --compiler
./mac/build.sh
open build/mac/Cadet.app
```

The build also writes `build/mac/Cadet-arm64.zip` and its SHA-256 file. It signs the bundle ad hoc before moving it into the workspace. Use the ZIP to preserve the bundle if a synchronized folder adds Finder metadata. This local developer build has no Developer ID or notarization.

```sh
./mac/check.sh
./spaces/repl.sh --check
```

The first check extracts the ZIP, verifies signatures, boots the bundled guest and tests an edited fork, failed compilation, reopening without a compiler, removal of a binding and invalid input. It uses copies of the verified toolchain downloads from the build cache. It briefly opens a test window with disposable Spaces. To save a preview of that window, run `CADET_PREVIEW="$PWD/build/mac/Studio.png" ./mac/check.sh`.

With the full proof tools installed via `./tools.sh`, run `./display/prove.sh`. GNATprove covers the [SPARK display project](../display/display.gpr). It assumes the machine interfaces and does not verify AppKit, hosted policy, Apple virtualization, DMA or arbitrary replacements for the painter. The guest transition rules, TLA+ models and Lean theorems are unchanged.
