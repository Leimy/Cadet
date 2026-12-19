# User programs in Cadet

The kernel's implementation language and the language of an actor can be independent choices. Keep SPARK for Keel. Give each userspace language a thin binding to the same message and capability interface.

The [four-CPU guest](README.md) runs these programs in EL0.

| Program | Language | Static stack frame reported by Clang |
|---|---|---:|
| [Scheduler](scheduler.c) | C17 | 64 bytes |
| [Client, cancellation continuation and competing job](actors.c) | C17 | 32 bytes each |
| [Compiler workload](compiler.cc) | C++20 | 48 bytes |

Apple Clang 21 emitted AArch64 ELF objects for both languages. The linked user code including veneers occupies 856 bytes on this build. The frame sizes apply to these functions and flags. They are not whole-program stack bounds. The compiler has a separate address space. The medium job shares the scheduler's domain. Each client shares its domain with its cancellation continuation and the two have separate stacks.

## A small boundary

Read [cadet.h](cadet.h) and [stubs.S](stubs.S) side by side. Arguments arrive in integer registers. The syscall veneer selects an operation in x8 and issues SVC. A single word returns in x0 and a two-word record in x0 and x1. C++ uses C linkage for the boundary and can use classes internally. The compiler object's local accumulator survives both a voluntary yield and interrupt-driven preemption. Neither language receives a kernel pointer, an Ada object or an ambient right to name someone else's budget.

The scheduler can make a choice using ordinary C.

```c
snapshot s = observe();
word job = choose(s, other_ready);
word result = dispatch(job, s.version, 1);
```

A RETRY causes the scheduler to obtain a fresh snapshot and recompute the job. The caller supplies its local dispatch selector. The kernel authenticates the role and checks ownership. The [fixture operations](test.h) arrange the experiment and should stay separate from any application ABI.

## What an application would still need

These are freestanding, statically linked programs with fixed entry points. They require no C library, allocator, global constructors or hosted startup. The [build](build.sh) disables C++ exceptions and RTTI and restricts generated code to integer registers. This is a tested subset. It does not establish compatibility with arbitrary hosted C or C++ programs. The SPARK proofs give no memory-safety guarantee for a C or C++ actor.

For the next step, give a program a startup record containing its initial capability selectors and a bounded memory region. Run a C and a C++ implementation of one service against the same client. Let the C++ wrapper represent a reply ticket as a move-only object, with the kernel still enforcing single use. Add library features in userspace as programs need them. A write operation could send a message to the output service bound in that program's startup record.

Keep the low-level ABI small enough for independent bindings. A future Zig experiment could start with one exported entry point and the same message round trip. This guest uses neither Zig nor Rust. Nervous can keep its own syntax, runtime and deployment choices.

## Lua

The [host test driver](check.lua) boots each guest, reads its report and checks it against QEMU traces. The [policy guest](../policy/README.md) also runs Lua 5.4.8 in a dedicated EL0 address space. It loads either a Lua or a Fennel policy with a 64 KiB arena. Only the pinned policy actor has access to FP and SIMD registers. A second such actor would require saving or isolating that register state.
