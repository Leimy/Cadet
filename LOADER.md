# A first native actor for Cadet

**Proposal.** Start with a statically linked, little-endian AArch64 ELF64 executable for each native actor. Define Cadet's own startup contract. Store the executable as an immutable Space revision. Let the launcher supply the namespace bindings and sponsor at launch time.

That separation matters when the same clerk runs against two different quotes. Both launches can use exactly the same program bytes. The first clerk receives a handle for Alice's fork as `work`. The second receives a handle for Bob's fork. Each launch has its own CPU grant and reply destination. Replacing the executable creates a new revision, just like changing a saved Fennel definition.

## What already exists

[The current linker script](policy/map.ld) lays out the kernel, actors, page tables, stacks and Lua VM together. [The build](formula/build.sh) produces a whole-system ELF and a flat image for QEMU. Inspect it with the cross toolchain in your path.

```sh
aarch64-elf-readelf -h -l build/formula/storage.elf
```

The entry at `0x40080000` starts the system. The [storage experiment](storage/README.md) loads a Lua chunk into a VM that's already there. Native programs will need their own address spaces, startup code and a way to transfer larger objects than the current 448-byte chunk.

## What to build first

1. **A linkable runtime.** Link each actor with a small `crt0.o` entry stub and `libcadet.a` containing IPC, lookup, reply and exit functions. Give the entry stub a 16-byte-aligned stack and a pointer in `x0` to a versioned startup record. Include its size, handles for namespace lookup and replies, and a reference to the admitted grant. Keel enforces the grant independently of the record.
2. **A loader actor.** Read one pinned revision and its [ELF program headers](https://gabi.xinuos.com/elf/07-pheader.html). Accept fixed-address `ET_EXEC` for this first experiment. Check file and memory bounds, page alignment, permissions and entry address. For each `PT_LOAD`, copy the file bytes and zero the remaining memory, including uninitialized globals. Keep code read-only and executable, data and stack writable and non-executable. Reject overlaps, interpreters and dynamic linking. Ask Keel to map the pages and start the actor in user mode (EL0). Keep file parsing outside Keel.
3. **A launch test.** Build a clerk that reads units and rate from `work` and replies with their product. Launch it twice with different bindings and separate grants from the same sponsor. Verify zeroed globals on each launch, independent results and measured charges. Replace the clerk in the Space and launch again without rebuilding the kernel. Record the executable revision alongside the input revisions so a delayed answer can be checked at merge.

The first experiment can load from a built-in byte array to test the runtime and mapping path, then swap in a Space reader. A shared runtime and relocations can wait until several actors demonstrate the memory cost of static linking.

## Why ELF?

| Choice | Trade-off for Cadet |
|---|---|
| [ELF64](https://gabi.xinuos.com/elf/07-pheader.html) | Our cross linker and inspection tools already use it. A small loader can work from loadable segments without a symbol table. |
| [9front a.out](https://raw.githubusercontent.com/9front/9front/front/sys/man/6/a.out) | An appealing compact text/data/bss layout. We'd need an emitting tool or conversion step in this build. |
| [Mach-O](https://developer.apple.com/library/archive/documentation/Performance/Conceptual/CodeFootprint/Articles/MachOOverview.html) | Familiar on the Mac. Its load commands would add a second executable format to the current guest toolchain. |
| Our own binary format | We could minimize header size, at the cost of maintaining a packer, reader and inspection tools. A small Cadet startup record already gives us control over actor semantics. |

ELF describes how to lay out the bytes. Cadet still defines what an actor can ask for, where its messages go and who pays for its CPU time.
