# Boot one actor

**The first actor is the only one the board supplies.** It enters user mode with a finite grant. To start a second actor it makes the same request that the second actor can make to start a third. There is no test for the caller being the initial actor when checking creation authority.

This is an opt-in native Keel boot profile. The existing Cadet REPL, network, SQL and display guests still use [the resident dispatchers and issuer](../README.md). The profiles share the AArch64 trap frame, GIC setup, exception vectors, page definitions and native ELF layout. This path replaces the C dispatcher and board setup with SPARK and assembly.

## Try it

From `keel-spark`, after [toolchain setup](../../README.md#reproduce-on-apple-silicon), run the following. Once built, the Python commands need only QEMU and the build products.

```sh
./native/build.sh --initial
python3 native/initial/run.py hvf
python3 native/initial/run.py hvf --no-create
python3 native/initial/run.py hvf --spare 7 --ms 250
```

Use `tcg` in place of `hvf` for emulation. In the default run on a 24 MHz guest the first three messages are

```text
enter depth=0 rights=3 free=2 ticks=2400000
enter depth=1 rights=3 free=1 ticks=2100000
enter depth=2 rights=3 free=0 ticks=1837500
```

Read the rows in time order. There is **one** 100 ms endowment. The initial actor keeps some of it and lends 87.5 ms to its child. The child does the same. Each parent is suspended until its child returns, faults or runs out of time. Adding the rows would count the delegated time several times. `depth` is just an argument passed by the example program.

`rights=3` means the actor has both construction (value 1) and serial console access (value 2). `free=2` gives it room for two more live contexts. Creation uses one and delegates a chosen number of spare contexts. `--no-create` leaves the initial actor two spare contexts and a console. The identical ELF asks to create a child and gets `Denied`. The third command changes only the board grant and allows eight instances.

## Follow a creation

1. [The launcher](../../native/initial/run.py) tells QEMU to load the kernel image and one separately linked, trusted AArch64 ELF. It sets three words at `0x400a0000` for rights, spare contexts and milliseconds. This memory has no user mapping. QEMU supplies the ELF segments. The kernel contains no ELF parser or application code.
2. [Entry](entry.S) installs the timer and calls [Machine.Boot](machine.adb). Keel checks the endowment, converts milliseconds to ticks, builds **one** user address space and arms the timer before the first `eret`. The first actor can time out too.
3. [Chain](../../native/initial/chain.adb) decides whether to create a child, which rights to delegate and how much time to offer. The code starts again at the same ELF entry point with independent registers, writable data and stack. This is fresh execution, with no copying of the parent's live state.
4. [The user stub](../../native/initial/ports.S) issues `svc #1`. The trap saves the caller and charges elapsed ticks before considering its request. [Grants.Split](grants.adb) checks the caller's actual rights, the requested subset, memory capacity and positive CPU amount. It must leave time for the caller. Refusal changes no allocation. The time already used by the caller stays spent.
5. [Regions](regions.adb) constructs the new translation tables on demand. User code is shared read-only. Each actor gets 32 KiB of private data initialized from the same template and a cleared 16 KiB stack. The UART is mapped only with permission. A reused slot gets fresh memory and translations.
6. Returning from the actor issues `svc #2`. On return, timeout or fault Keel retires that execution, reclaims its capacity and credits unused ticks to the immediate parent once. The suspended parent continues just after its system call. When no parent remains, the board powers off.

## What the kernel knows

Keel needs the running frame, which mappings it may use, which rights it can pass, the available backing memory, remaining ticks and where to return. It needs no name, job description, sponsor database, role list or knowledge of the requested chain length. The caller's saved grant authenticates the operation. Passing the number 1 alone grants nothing.

| Interface | Registers |
|---|---|
| First entry at `0x400a1000` | `x0–x4` hold an application word, rights, spare capacity, tick grant and timer frequency |
| Create and run, `svc #1` | `x0–x4` hold the constructor selector, child rights, spare capacity to pass, child ticks and application word |
| Finish, `svc #2` | `x0` holds the result |
| Parent resumes | `x0–x3` hold status, result, updated parent balance and ticks returned by this child |

**Still fixed.** The board provides a single trusted program template, two kinds of rights, one UART mapping and storage for eight simultaneous contexts. One CPU runs a synchronous chain. Other virtual CPUs stay powered off. Parents can make more children in sequence. Children cannot outlive their callers or select a different executable. The timer charges guest execution from dispatch through trap entry. Kernel work between those intervals costs machine time outside the grant. A root timeout ends this boot. Recovery supervision remains a separate design question.

## Evidence and limits

```sh
./kernel/initial/prove.sh
python3 native/initial/run.py tcg --check
python3 native/initial/run.py hvf --check
```

GNATprove checks [resource contracts](grants.ads), the user-visible page set, initialization and runtime checks. [The second ELF](../../native/initial/audit.adb) exercises denials, a real unmapped device access, a child that spins until preempted, a later creation in the reclaimed slot and expiry of the first actor. The emulated run also checks the exception trace. The ELF inputs, assembly, hardware timer, linker addresses and register transfers remain trusted boundaries. These proofs do not cover the whole machine or the separate multicore Cadet path.
