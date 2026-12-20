# Keel kernel source

**Start with [handle in dispatch.c](dispatch.c).** It receives an exception frame, CPU number, timestamp and interrupt flag. It returns the next frame to resume. [entry.S](entry.S) is the AArch64 side of that interface.

This directory is the starting point for the four-CPU native image used by `(cadet.connect :hvf :native)`. The [original SPARK model](../src/keel.adb) and the other bootable experiments have their own entry points. The native build links only the units listed in [native/build.sh](../native/build.sh).

## What belongs in Keel?

**Keep application policy in user space.** Keel protects memory, transfers bounded messages, enforces CPU grants and arbitrates withdrawal. A change in Space naming, storage, pricing or supervisor policy should require no kernel change. In review, ask what authority the hardware or kernel must enforce. Put the rest in an actor.

| Privileged mechanism | Source |
|---|---|
| Bring up four CPUs and save exception state | [entry.S](entry.S), [boot and traps](../inversion/four-boot.inc), [vectors](../vectors.inc), [GIC](../nested/gic.inc), [return to EL0](../inversion/four-return.inc) |
| Construct translation tables and switch address spaces | [page descriptors](../mmu/pages.adb), [per-domain mappings](../mux/mapping.adb), [MMU enable](../mux/enable.S), [native page layout](native-pages.c) |
| Check endpoint operations, deliver register messages and arm the timer | [dispatch.c](dispatch.c), [IPC selectors](ipc.h) |
| Set up a fresh user frame and instruction cache | [launch.inc](launch.inc) |
| Charge elapsed ticks and return unused credit | [SPARK credit book](../budget/credit.adb), [Ada adapter](fuel.adb) |
| Arbitrate a single-use conditional operation against withdrawal | [delegation.inc](delegation.inc) |

### Follow a redirect across the boundary

1. **Mac.** [The REPL](../spaces/guest.lua) resolves names, pins versions and stages the program. [The storage worker](../storage/live.inc) reserves a sponsor's credit in SQLite.
2. **Guest user mode.** The [input endpoint](../native/transport.c) reads the serial frame. It maps the requested label to a position in the allowed list. An unknown name maps to zero. Only the position and range enter the kernel. For a normal call the corresponding registers carry two opaque input words.
3. **Keel.** CPU 1 posts the message. CPU 2 converts the admitted grant into timer ticks. CPU 0 transfers to [the EL0 loader](../native/loader.c), then starts the loaded actor on its own pages. The loader alone interprets the ELF format.
4. **Guest user mode.** The [supervisor](../native/router.c) proposes a conditional operation. CPU 3 forwards the acknowledgement. The guest continues executing. CPU 1 can withdraw the permit while CPU 0 runs.
5. **Keel.** A timer interrupt ends the grant. Otherwise the final system call consumes the permit atomically. A valid caller needs a matching ticket, a live permit and an in-range choice. The [clerk](../native/clerk.c) has a different interface, with two numbered input slots and one reply.
6. **Guest user mode and Mac.** CPU 3 translates the kernel result into the wire protocol. SQLite settles the bill. The REPL validates the versions before publishing a binding or a total.

The supervisor uses address space ID 4 and the clerk uses ID 6. Their virtual addresses match, their physical pages differ. The loader runs under ID 5. Only the trusted input and output actors have user mappings for the serial device. The kernel still has a privileged emergency console on the failure path.

### Limits of the prototype

This is a fixed deployment. CPU roles, message sizes, two actor roots, the image layout and one outstanding request are built in. The trusted host and input actor choose which handles to issue. Keel enforces the resulting authority. A general capability allocator, dynamic scheduler and independently restartable device services remain future work.

The standalone formula and storage test images still use [their own dispatcher](../formula/live.c) with privileged test transport. The link check below applies to the interactive native image only. See [verification scope](../VERIFICATION.md) for the individual SPARK and model-checking results. The C and assembly in this image have no whole-kernel proof.

## Check the boundary

From the repository root after [toolchain setup](../README.md#reproduce-on-apple-silicon), run

```sh
./native/build.sh
. ./env.sh
aarch64-elf-size -A build/native/guest.elf
sh kernel/check-layout.sh
CADET_ACCEL=hvf ./spaces/repl.sh --fresh native/routes.fnl
```

The [linker script](../policy/map.ld) assigns privileged code to `.kernel` and the built-in user code to `.user`. [The build check](check-layout.sh) verifies input object placement and checks the live kernel's C dependencies. Inspect `build/native/guest.map` for individual symbols. Section sizes include padding and read-only data. Writable state, stacks, translation tables and separately loaded actors have separate footprints.
