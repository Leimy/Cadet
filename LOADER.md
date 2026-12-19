# Run a native clerk from a program Space

A clerk multiplies `units` by `rate`. You can change **which clerk** runs and **whose quote** it sees independently, without rebuilding or rebooting the guest. The four-CPU guest starts with an ELF loader. The application arrives later over its serial link.

## Build once

From the Keel directory, use the [cross toolchain](README.md#reproduce-on-apple-silicon) and QEMU. The first command builds the guest and runtime. The second links a standalone program against that runtime. You can repeat the second command while the guest is running.

```sh
./native/build.sh
./native/link.sh build/native/clerk.elf native/clerk.c
./spaces/repl.sh --fresh
```

A fresh REPL uses a disposable collection under `build/spaces`. Use `./spaces/repl.sh` without `--fresh` to keep using your normal collection. The example assumes unused names and an empty `main`.

## Choose code, data and settings

A **Space** is a named, versioned collection of records. A **fork** starts with a snapshot and keeps its own edits. A **binding** gives an actor a local name for a Space. A binding resembles an environment variable because the launcher can change what the program sees without recompiling it. The value of a binding is a reference to a Space. One such Space can hold many settings.

```text
worker/program ──► clerk    arch=aarch64   elf-aarch64=elf-…
worker/work    ──► quote    units=7        rate=6
worker/env     ──► laptop   arch=aarch64   (optional)
user/work      ──► main     units=7        rate=6
```

First create an empty program Space. `executable` copies the bytes into the collection and writes an object name into `elf-aarch64`. The original build path can go away. `show` displays the manifest. The Space can hold other architecture entries too.

```fennel
(cadet.new :clerk)
(cadet.put :clerk :arch :aarch64)
(cadet.executable :clerk :aarch64 "build/native/clerk.elf")
(cadet.show :clerk)
```

Now fork the data and give the worker its two required bindings. The worker calls its input `work`. You decide which fork that means.

```fennel
(cadet.put :main :units 7)
(cadet.put :main :rate 6)
(cadet.fork :main :quote)
(cadet.bind :worker :program :clerk)
(cadet.bind :worker :work :quote)
(cadet.bindings :worker)
```

Boot once with `:hvf` on Apple Silicon or `:tcg` for emulation. `spawn` sends a pinned copy of the selected ELF, two input values and a 50 ms grant. It returns a ticket. `collect` waits for that ticket and writes a successful, current answer to the pinned fork. Rebinding while a job is pending affects the next dispatch.

```fennel
(cadet.connect :hvf :native)
(cadet.spawn :worker :billing 50)
(cadet.collect)
(cadet.show :quote)
(cadet.show :main)
(cadet.reads :quote :total)
```

The quote now has `total=42`. Main still has just the inputs. A typical read set looks like this.

```fennel
{:units "1-1" :rate "1-2" "@clerk:arch" "1-1" "@clerk:elf-aarch64" "1-2"}
```

The first two versions are the records the native actor actually requested. The other two identify records used to select the program in a different Space. Replacing the program or changing a used input while the job runs makes collection stale. Changing them later can block a merge. The version `"0-0"` means a key was absent and had no known deletion. Adding a previously missing selection key can also change the decision.

## Replace the program while QEMU stays up

From a second terminal in the same directory, link a clerk that adds a fee of four.

```sh
./native/link.sh build/native/fee.elf native/clerk.c -DFEE=4
```

Back in Fennel, fork the **program** and replace only its AArch64 entry. Keep the same work binding.

```fennel
(cadet.fork :clerk :edited)
(cadet.executable :edited :aarch64 "build/native/fee.elf")
(cadet.bind :worker :program :edited)
(cadet.spawn :worker :billing 50)
(cadet.collect)
(cadet.diff :quote)
(cadet.merge :quote [:total])
(cadet.show :main)
```

Main now has `total=46`. The original clerk is unchanged. Publishing the code is an independent choice. To promote just the executable to the parent program, use `(cadet.merge :edited [:elf-aarch64])`. The recorded result still identifies the program Space used for the calculation. For another quote based on the updated parent, fork `main` again.

## Override architecture like a setting

A program fork can change its own `:arch`. To share a setting across programs, bind a separate configuration Space as `env`. This example gives the laptop its own override of a RISC-V default.

```fennel
(cadet.new :defaults)
(cadet.put :defaults :arch :riscv64)
(cadet.fork :defaults :laptop)
(cadet.put :laptop :arch :aarch64)
(cadet.bind :worker :env :laptop)
(cadet.run :worker :env (fn [s] (s.get :arch)))
(cadet.get :defaults :arch)
(cadet.disconnect)
```

Resolution tries the bound environment's `arch`, the program's `arch`, then the guest's reported architecture. Only the consulted records become dependencies. A fork takes a snapshot, so subsequent changes to defaults do not propagate automatically. An incompatible request fails before dispatch. The guest also checks the actual ELF header. This version runs AArch64 only. Cross-machine placement remains future work.

## What runs where

- **Mac.** The REPL holds session bindings, snapshots the inputs and sends the executable over a private serial connection. The collection keeps immutable files named `.elf-XXXXXX` beside the Space directories. Forks and selective merges share them by reference. Keep these files with the collection when copying it. Old objects are retained. Bindings disappear when the REPL exits.
- **Guest CPU 1** receives the request. **CPU 2** admits a 1–250 ms grant. **CPU 0** runs [the user-mode loader](native/loader.c), then the clerk in a separate address space. **CPU 3** returns the reply. One request can be outstanding at a time.
- **Runtime.** [The startup stub](native/crt0.c) receives a versioned [startup record](native/actor.h) in `x0` and calls `actor`. [libcadet.a](native/runtime.c) provides `cadet_get` and `cadet_reply`. Keel tracks actual input reads on calls through the launch's `work` handle. Returning a signed integer replies to the caller. The current interface supports integer `units` and `rate` and a single `total` result.
- **Time.** Keel meters the clerk and its reads under one deadline. Loading and transport are outside this grant. An invalid image returns `invalid-elf` with zero clerk ticks. Exhaustion or a fault publishes nothing. These live grants are per dispatch. For persistent credit and recovery across boots, [stage the same clerk in SQLite](storage/NATIVE.md) with `cadet.stage` and run the native storage guest.
- **Format.** The [link script](native/actor.ld.S) emits a static little-endian AArch64 ELF64 `ET_EXEC` with exactly two [loadable segments](https://gabi.xinuos.com/elf/07-pheader.html). The loader checks bounds, permissions and the entry point, copies initialized bytes and clears the rest of both windows and the stack. [Fixed mappings](native/service.c) give the clerk 32 KiB of executable read-only code, 32 KiB of writable data and a 16 KiB stack. Images can be up to 64 KiB. Use trusted, integer-only actors linked with this runtime. Dynamic libraries, general OS binaries and persistent process state are outside this prototype.

## Repeat the checks

Run `./native/check.sh hvf` and `./native/check.sh tcg` after the build. [The test](native/check.fnl) links a new actor during one boot, changes bindings and inputs, rejects incompatible images, exhausts a 2 ms grant and reuses the guest. It checks that the boot image is byte-for-byte unchanged. [A fresh session](native/reopen.fnl) reopens the compacted Spaces after moving the original ELF files, then selectively merges the program and launches it again.

## Why ELF?

| Choice | Trade-off for Cadet |
|---|---|
| [ELF64](https://gabi.xinuos.com/elf/07-pheader.html) | Our cross linker and inspection tools already use it. A small loader can work from loadable segments without a symbol table. |
| [9front a.out](https://raw.githubusercontent.com/9front/9front/front/sys/man/6/a.out) | An appealing compact text/data/bss layout. We'd need an emitting tool or conversion step in this build. |
| [Mach-O](https://developer.apple.com/library/archive/documentation/Performance/Conceptual/CodeFootprint/Articles/MachOOverview.html) | Familiar on the Mac. Its load commands would add a second executable format to the current guest toolchain. |
| Our own binary format | We could minimize header size, at the cost of maintaining a packer, reader and inspection tools. A small Cadet startup record already gives us control over actor semantics. |

ELF describes how to lay out the bytes. Cadet still defines what an actor can ask for, where its messages go and who pays for its CPU time.
