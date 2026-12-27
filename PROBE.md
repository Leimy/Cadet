# Original Keel SPARK experiment

18 December 2026 · Cadet research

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

Run in this directory with the [Fennel runner](host/README.md), QEMU and optionally the signed 9vz launcher. The tool script checks SHA-256 digests and extracts to `.tools/` by default. Set `KEEL_TOOLS` to an absolute directory to use an external cache. The tests on this Mac used a temporary cache. No system toolchain installation is needed.

```sh
./tools.sh
./prove.sh
./fnl run.fnl hvf
./fnl run.fnl tcg
NINE_VZ="$HOME/srcs/9vz/9vz" ./fnl run.fnl vz
```

Use `./build.sh` for just the build. Inspect `build/probe.dis`, `build/probe.map` and `build/proof/gnatprove/gnatprove.out`. The bare image is `build/probe.img`. For a direct run use `9vz -kernel build/probe.img -cpus 1 -mem 1 -nonet`. Use the Fennel wrapper for a timeout and state check.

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
