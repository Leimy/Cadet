# Draw on Keel from a Fennel terminal

Open a temporary desktop from the Keel checkout.

```sh
./display/terminal.sh --demo
```

**Press Return.** The demo leaves `(cadet.draw :artist :dawn)` at the prompt. A SPARK program running in Keel will repaint the upper view. The lower view belongs to a different binding. Try changing the last argument to `:night` or `:dusk`.

The left pane is the regular [Cadet Fennel shell](../spaces/REPL.md). Fennel makes a useful shell here because the things you inspect, change and pass to the next command are the same actors, namespaces and Spaces you program with. The window borrows a simple idea from Rio. Previous commands stay visible and you can bring one back for editing. The host runs the shell and draws its text. The two landscape images come from the guest.

| Action | Effect |
|---|---|
| Return | Submit the current line. Fennel shows `.. ` for an incomplete expression. |
| Click a previous prompt line | Recall that line for editing. Press Return to run it. |
| Up or Down | Step through command history. |
| Left, Right, Home (Ctrl-A), End (Ctrl-E), Backspace | Edit the current line. |
| Ctrl-K, Ctrl-Y | Cut from the caret to the end of the line, then paste the last cut at the caret. |
| Escape or Ctrl-U | Clear the current line. |
| Page Up, Page Down or wheel | Scroll the transcript. |
| Ctrl-D on an empty line | Leave the shell and close the window. |

Try typing `(+ 20`, Return, then `22)` and Return. The result should be 42. Mouse selection is optional. This is a single text window with line recall and two image slots. It does not implement Rio's window manager or arbitrary selection execution. Keep the window at least 770 × 586 to see both images.

## What is bound?

**A surface is a named destination for pixels.** Cadet records the destination as a Space with `kind = draw-v1`. The image lives in the terminal, separate from the Space journal. The name and the actor's binding can survive a restart. Draw again to restore the pixels. The terminal keeps two destinations in view. Opening a third replaces the oldest visible entry.

A **binding** gives an actor a local name for something. The actor's `:program` names a Space containing its executable. Its `:surface` selects where this launch can draw. You can redirect the output by changing one binding. You can also fork a namespace and leave the first actor alone.

For a blank, temporary session use `./display/terminal.sh --fresh`. For the saved collection use `./display/terminal.sh` with no arguments. The demo and fresh modes discard their collections when the window closes. Use one shell per collection.

First install the example program and create the two destinations.

```fennel
(cadet.painter)
(cadet.surface :sky)
(cadet.surface :harbor)
```

Give the artist its program and its first surface. An actor's first binding creates its namespace.

```fennel
(cadet.bind :artist :program :painter)
(cadet.bind :artist :surface :sky)
(cadet.bindings :artist)
(cadet.draw :artist :dusk)
```

The receipt should contain `{:pixels 92160 :surface "sky" :theme "dusk"}`. Now have a second actor run the same program on another surface.

```fennel
(cadet.fork-actor :artist :other)
(cadet.bind :other :surface :harbor)
(cadet.draw :other :night)
(cadet.bindings :artist)
(cadet.bindings :other)
```

Both actors have the same local slot. Only the second one points to the harbor. Remove its binding with `(cadet.remove :ns_other :surface)`. Its next draw is refused before boot. Bind it again to restore access. This check applies at launch. Changing a binding cannot withdraw an already submitted frame.

In a plain `./spaces/repl.sh` session the same commands open a standalone Drawterm window for three seconds per frame. No `cadet.connect` call is required.

## Follow one frame

1. The [hosted REPL](../spaces/guest.lua) resolves the namespace once and reads the immutable program object from the collection. The [launcher](host.py) checks the ELF and fills a reserved 32 KiB slot in a private copy of the boot image. This board accepts one read-only, position-independent AArch64 segment with entry zero and one palette argument. Rebuild [scene.adb](scene.adb) with `./display/build.sh`. To update an existing program Space, run `(cadet.executable :painter :aarch64 "build/display/scene.elf")`. Installing with `cadet.painter` preserves an existing image.
2. Your signed 9vz launcher starts a diskless, single-CPU Keel VM on Apple Virtualization with its console listener on port 9004. The [boot mapping](board.adb) assigns distinct EL0 roots, stacks and executable pages. The trusted device service alone gets PCI and DMA mappings. The [painter](client.S) checks that calling slot 2 fails, then uses its sole installed selector, slot 1.
3. The [SPARK scene](scene.adb) computes two pixels at a time. Each of 46,080 synchronous calls carries their colors in one register. Keel's existing [IPC dispatcher](../ipc/rendezvous.adb) supplies a fresh ticket to the passive service. The [SPARK service](surface.adb) calculates the row and column from that ticket, forces opaque alpha and emits a bounded libdraw `y` upload per row followed by a `v` flush.
4. The [SPARK VirtIO driver](virtio.adb) configures the VZ PCI device and split queues. The service connects to host CID 2, port 9004 and follows [VirtIO socket credit accounting](https://raw.githubusercontent.com/oasis-tcs/virtio-spec/master/device-types/vsock/description.tex). There is no TCP, Ethernet or QEMU relay on this path.
5. The 9vz console option gives [a small receiver](receive.py) the accepted stream on descriptors 0 and 1. It validates image zero, all 240 ordered rectangles, the alpha bytes and flush before acknowledging. The guest exits after the final reply. The launcher publishes only a complete frame from a successful boot. The [terminal](terminal.py) places that frame in the named rectangle, then sends the composed window through the [local 9P client](../net/drawterm.py) to Cocoa Drawterm with `-D`. The guest never receives a host path, keyboard, clipboard or general 9P session.

## Boundaries and costs

This is the [split-address-space IPC board](../mmu/README.md) on Apple Virtualization. Each draw boots a fresh guest. The [multicore QEMU board](../net/STACK.md) and its persistent SQLite sponsors remain separate. The two IPC participants share the original finite test allowance charged on traps. Device completions are polled during a frame. The host imposes an eight-second VM deadline. This experiment has no preemptive sponsor ledger for painting or persistent sleeping display service. The host supplies a trusted service and owns surface placement. Its VZ PCI mappings are broad and there is no additional DMA isolation for an untrusted driver.

The guest program, surface service, PCI setup, queues and protocol logic are SPARK. AArch64 assembly handles the entry points, supervisor calls, MMIO register widths and barriers. Host-side Lua, Python and Objective-C handle the REPL, window and launch. There are no drawing, socket or terminal system calls in Keel.

## Build and check

Use the [AArch64 toolchain](../README.md#reproduce-on-apple-silicon), macOS command line tools, Python 3 and the earlier project's Cocoa Drawterm with `-D`. By default the launcher and viewer are `~/srcs/9vz/9vz` and `~/srcs/drawterm/drawterm`. Override with `NINE_VZ` and `CADET_DRAWTERM`.

```sh
./policy/host.sh             # once, for Lua and Fennel
./display/build.sh
./display/prove.sh
python3 -B display/check.py
./display/terminal.sh --check
```

The [headless tests](check.py) exercise malformed frames, ELF layout, forked namespaces, compaction, removal and reopening. The window test submits actual Fennel forms, checks multiline Return, repaints one destination, compares both rectangles with the guest buffers and reads back the entire screen through `/dev/draw`. See [the last verified frame](../build/display/terminal.png) and [proof scope](../VERIFICATION.md#drawing-over-vsock).
