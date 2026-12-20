# Keel · AArch64 SPARK feasibility experiment

**[Why work in a Space?](spaces/SPACES.md)** Try `./spaces/repl.sh --fresh` to prepare a quote on a fork, publish selected work and fund a saved Fennel calculation that follows the price. The [REPL guide and command reference](spaces/REPL.md) also has a preloaded `--demo`. Omit the flags to keep your work across sessions. A fresh checkout only needs `./policy/host.sh` to prepare the REPL tools. No VM is required.

18 December 2026 · Cadet research

Keel is a collection of separately bootable experiments for Cadet. Each image tests a small part of the proposed kernel. The original experiment is described below.

**Start here** · Read the [Cadet handoff](CADET.md) or [ping Cadet](net/README.md) with separate EL0 driver and IP actors. Follow [capabilities](caps/README.md) through [multicore revocation](quorum/README.md) and [external supervision](relief/README.md). The [hosted Space](spaces/README.md) streams four-CPU recovery events to independent readers over host TCP. The [verification report](VERIFICATION.md) tracks the TLA+, Lean and SPARK evidence.

Generated logs, disassembly, tools and images stay out of Git. Links under `build/` refer to local output from the corresponding experiment.

**Decision** · [Use SPARK for Keel](LANGUAGE.md). The note covers the proof boundary, the next IPC experiment and when to revisit Pre-Scheme and Cmm.

A freestanding [SPARK function](src/keel.adb) transfers one CPU budget between a client and a passive server. The same direct-boot image ran on an Apple silicon Mac with the existing 9vz launcher, QEMU HVF and QEMU TCG. The original experiment runs entirely in EL1. The [EL0 follow-up](el0/README.md) makes a real system call. The [IPC experiment](ipc/README.md) switches between a caller and a passive server.

## What ran

[The entry point](start.S) uses the [arm64 Image header](https://docs.kernel.org/arch/arm64/booting.html), sets up a 16 KiB stack at EL1 and configures FP/SIMD accesses to trap. It calls the [exercise](src/exercise.adb) with the binary64 quiet NaN bit pattern `0x7ff800000000cafe` in an integer register. The exercise runs nine transitions.

1. Donate 500 ticks to the server, spend 125 and cancel call 1.
2. Start call 2. Try a delayed reply for call 1, then a reply for call 2 on the wrong CPU. Both must leave the server holding 375 ticks and the exact message.
3. Accept the correct reply, charge more than the remaining budget and attempt a third call. The balance must stop at zero and the new call must fail.

Success returns the original 64 bits. Only the success path requests guest shutdown via PSCI. The failure path waits and the host harness times out. No disk, network, console driver, heap, Ada tasking or linked runtime library is involved. GNU ld reports 929 bytes of code and read-only data including the test, of which 176 bytes are Keel.Step. No cycle count is implied.

## Proof boundary

[The contract](src/keel.ads) covers all well-typed inputs. The context has one owner by construction. Step preserves its home CPU, never increases the budget, rejects operations on the wrong CPU, prevents ticket wrap and accepts a reply or cancellation only for the pending ticket. The test function's postcondition covers every 64-bit payload. On 18 December GNATprove discharged 14 checks across both units, including the contract cases, overflow checks and termination.

A negative control removed the ticket comparison in a disposable copy. GNATprove rejected the reply/cancel case. Both QEMU engines then waited in the failure path instead of completing.

The proof assumes serialized transitions, a trusted CPU ID and decoded operation, and a single context lifetime. Tickets distinguish requests within that lifetime. A real kernel must authenticate the endpoint, protect against slot reuse, serialize access, account for elapsed time and enforce preemption. There is no proof here of the assembly, linker, compiler, multicore behavior, deadline satisfaction or actual IPC. Proof and execution share the Ada sources. The cross-compiler emits target properties with `-gnatet`, and the project supplies them to GNATprove with `-gnateT`.

## Reproduce on Apple silicon

The [Alire GNAT FSF releases](https://github.com/alire-project/GNAT-FSF-builds/releases) supply GNAT and GNATprove 16.1.0 and GPRbuild 26. The bare-metal compiler needs a System declaration. This subset needs only the [Light profile's system.ads](https://github.com/AdaCore/bb-runtimes/blob/854b50ec30e7abb1874e56e0a1c5b32b76d40137/aarch64/__init__.py#L71-L76). Using additional Ada facilities may require more runtime units. [GCC's general-registers-only flag](https://gcc.gnu.org/onlinedocs/gcc/AArch64-Options.html) applies to compiler output. Inspect hand assembly separately.

Run in this directory with Python 3, QEMU and optionally the signed 9vz launcher. The tool script checks SHA-256 digests and extracts to `.tools/` by default. Set `KEEL_TOOLS` to an absolute directory to use an external cache. The tests on this Mac used a temporary cache. No system toolchain installation is needed.

```sh
./tools.sh
./prove.sh
python3 run.py hvf
python3 run.py tcg
NINE_VZ="$HOME/srcs/9vz/9vz" python3 run.py vz
```

Use `./build.sh` for just the build. Inspect `build/probe.dis`, `build/probe.map` and `build/proof/gnatprove/gnatprove.out`. The bare image is `build/probe.img`. For a direct run use `9vz -kernel build/probe.img -cpus 1 -mem 1 -nonet`. Use the Python wrapper for a timeout and state check.

## Timing on this Mac

Run each engine with `--bench`. After one warm-up, five pairs of fresh launches measure wall time from launching the process to exit. Each pair runs one exercise and then a million. Only the loop count changes between the two images. The last column takes the median of the five paired differences.

| Engine | One exercise | One million | Additional time |
| --- | ---: | ---: | ---: |
| 9vz with Virtualization.framework | 80.81 ms | 105.03 ms | 23.38 ms |
| QEMU 11.1.3 with HVF | 21.72 ms | 45.93 ms | 24.39 ms |
| QEMU 11.1.3 with TCG | 21.14 ms | 191.59 ms | 170.45 ms |

All runs use one vCPU and 1 GiB of guest RAM. Host scheduling and launch variability influence the estimates. The hardware-backed results are close enough to treat as a tie on this workload. QEMU HVF has lower launch overhead. The loop measures ordinary function calls in EL1. Real IPC needs an independent benchmark with exception entry, address-space changes and return to EL0.

## Design implications

- Begin with one active CPU. Give every scheduling context a home and serialize updates there. The first multicore design can send remote requests to that owner. Before migration, model an in-flight reply racing with cancellation and handoff. Two CPUs independently committing from copies of the same old context would violate exclusivity.
- Keep messages as opaque bits. Before enabling user FP/SIMD, preserve or isolate each thread's vector registers and FP control/status across context switches. The probe only demonstrates payload transfer.
- Keep paging policy in a user service. The kernel must still track physical-frame authority, mapping lifetime and TLB invalidation. Bounded pools can provide dynamic object lifetimes without a general-purpose heap.
- [Two-context IPC](ipc/README.md) now exercises call and reply. The [MMU experiment](mmu/README.md) compares shared and separate user mappings. General scheduling and budget preemption remain open. See the [debugging design notes](DEBUGGING.md) for handling a fault during budget donation.
- [Revocable endpoint handles](caps/README.md) add a protected slot lookup and epoch check. A separate demo sends a call-only grant in a reply and revokes it.
- [Nested IPC and cancellation](nested/README.md) donate one budget through a mux to a compiler and interrupt a spinning worker for a timeout or explicit client cancellation.
- [Two live clients and one persistent mux](mux/README.md) cancel one request, charge bounded cleanup to its caller and compare scheduling the other client before and after cleanup.
- [Supervisor recovery in userspace](recovery/README.md) tests a finite maintenance fund under repeated cancellation, alias handles, abandoned reservations and a stuck recovery job.
- [Revocable budget capabilities](budget/README.md) interrupt a child or grandchild, reclaim unused ticks once and test a separate sibling grant. A TLA+ model explores remote stop acknowledgement.
- [Changing a parked actor’s sponsor](refuel/README.md) resumes one interrupted child on a different actor’s budget and checks the return address, registers, stack and both accounts.
- [Changing sponsors during nested IPC](relay/README.md) preserves both reply tickets, measures blocked time separately from donated execution and tests cancellation after funding.
- [Funding the mux after the compiler replies](delivery/README.md) exhausts the return reserve, resumes the same mux twice and tests cancellation at zero credit.
- [Interprocess tail calls](tail/README.md) move one reply right to the compiler and race cancellation against direct delivery while the mux serves another client.
- [Four servers on one donation](pipeline/README.md) follows one affine reply right and budget through three forwards and compares cancellation instruction traces at every depth.
- [Fork/join with partial completion](forkjoin/README.md) settles finished workers immediately and compares cancellation across group sizes and completion counts.
- [Userspace quorum and two-CPU revocation](quorum/README.md) move voting to EL0 and measure how long a remote stop takes. The [grant specification](quorum/SPEC.md) separates accounting from the machine port.
- [Two CPUs race reply and cancellation](duplex/README.md) with a per-call decision and a single accounting owner. [Actor activation](duplex/ACTORS.md) exercises one protected server template.
- [Two callers race for a dormant actor](passive/README.md) with independent grants, a migrating receive continuation and timer expiry on either CPU.
- [Four CPUs and priority inheritance](inversion/README.md) let a userspace scheduler boost the compiler during a background build while Keel preserves the original payer.
- [Remote cancellation during priority inheritance](inversion/WITHDRAWAL.md) interrupts the compiler and lets userspace decide whether the remaining waiters still justify a boost.
- [Delayed interrupts across compiler handoff](inversion/EPOCHS.md) use dispatch epochs to preserve the new caller’s timer and continuation while an old notification is acknowledged.
- [Concurrent cancellations and versioned dispatch](coalesce/README.md) exercise a C scheduler and C++ actor on four CPUs. See the [userspace ABI](coalesce/USERSPACE.md) and [model verification report](VERIFICATION.md).
- [Helping a stalled sender](coalesce/HELPING.md) lets a second CPU ring the same notification and tests what happens when both send.
- [Lua and Fennel scheduling policies](policy/README.md) run in a separate EL0 address space with a hardware deadline, a domain reserve and C fallback.
- [Supervising the supervisor](policy/GUARD.md) uses a small Sextant library in Fennel to bind a separately funded recovery actor. A four-CPU guest forces failures in both actors.
- [External supervision](relief/README.md) races two recovery capabilities and installs one replacement with its sponsor's credit.
- [The hosted Space](spaces/README.md) replays recovery reports over loopback TCP and exercises cursors, lost replies, duplicate suppression and generation changes.
- [A Space formula on four CPUs](formula/README.md) exhausts a sponsor's timer grant while the writer continues. Refueling resumes the interrupted Lua call. A newer rate invalidates the old result.
- [Talk to a running guest](formula/LIVE.md) from Fennel. Use a fork to keep working through disconnection and [reconcile changes at merge](spaces/OFFLINE.md).
- [Boot twice, compute once](storage/README.md). The guest loads a Fennel program from a hosted SQLite Space. Sponsor balances survive reboots. Kill the server during publication and recover the paid answer without another charge.
- [Disconnect during a native job](LOADER.md#disconnect-and-come-back). Leave a funded clerk running, reopen the REPL and collect its saved answer.
- [Revoke a running supervisor](LOADER.md#revoke-a-running-supervisor). Keel checks the delegation on the final system call, with the supervisor and clerk in separate address spaces.
- [Mount a worker’s namespace](spaces/REPL.md#mount-a-namespace-or-delegate-one-change) and let a supervisor redirect work without handing it a data view.
- [Restart with two workers](LOADER.md#restart-with-two-workers). Fork a saved actor namespace, redirect its work and run both clerks on separate quotes.
- [Run a native clerk](LOADER.md). Link an AArch64 ELF with `libcadet.a`. Fork the program or its data, then change the executable while the four-CPU guest stays up.
- [Recover a paid native clerk](storage/NATIVE.md). Kill the SQLite server during publication, restart it and boot a new guest. Import the paid answer into the original fork without running the clerk twice.
