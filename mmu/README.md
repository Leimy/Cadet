# Keel · What does memory protection cost?

18 December 2026 · Optional AArch64 experiment on one vCPU

Keep the kernel protected. Group actors by which failures they can afford to share. A Cadet Space names data and services. Its membership alone grants no right to read another actor's memory.

A managed runtime could enforce isolation inside a domain if it controls the code loader, references and all escapes through native calls, shared buffers and generated code. An ordinary type-safe shared heap can still expose a reference to the wrong actor. A faulty runtime or collector puts every actor in that domain at risk. [Singularity's isolation experiments](https://www.microsoft.com/en-us/research/publication/deconstructing-process-isolation/) explored combining language enforcement with hardware domains.

## Experiment

All three images run the [same synchronous IPC](../ipc/README.md) with identical EL0 code and the same [64 KiB layout](map.ld). Each actor has a distinct stack. The off build leaves stage 1 disabled. Shared installs a single translation root. Split gives each actor a root with its peer's stack absent. Both map the same immutable EL0 code. Split switches TTBR0_EL1 on every EL0 restore, using distinct, fixed ASIDs and non-global user entries. There is no per-switch TLB flush. The published [IPC probe](../ipc/entry.S) still builds with the original layout and no MMU hooks enabled by default.

| Median ns per complete call and reply | Off | Shared | Split |
| --- | ---: | ---: | ---: |
| Apple Virtualization via 9vz | 70.63 | 70.00 | 96.85 |
| QEMU HVF | 70.70 | 70.43 | 95.70 |

[Bench](bench.py) rotates the three modes and alternates the boot order of two and one million round trips. Each value is the median of six paired differences divided by 999,998. The median within-round split penalty was 26.77 ns on 9vz and 25.31 ns on HVF. See [9vz samples](../build/mmu/vz.log) and [HVF samples](../build/mmu/hvf.log).

Treat off and shared as tied. Enabling translation also enables normal cacheable memory, so this measures the net change. Split adds root selection, two TTBR writes and barriers per round trip. This is a hot, tiny working set. We have no estimate here for cold table walks, revocation, many ASIDs, device DMA or multicore shootdowns. Boot subtraction also removes most table construction cost.

## What the hardware enforces

| Relative 4 KiB page | Contents | Access |
| --- | --- | --- |
| 0–1 | Kernel text and constants | EL1 read and execute |
| 2 | Shared user text | EL0 read and execute, EL1 read |
| 3–7 | Saved frames, scheduling state and kernel stack | EL1 read and write |
| 8–9 | Client and server stacks | Read and write in the owning map, both visible in shared |
| 10–15 | Table storage | EL1 read only after setup |

The [access tests](access.S) confirm an EL0 kernel read, page-table write and code write fault in both protected modes. They also check that each actor can read the other's stack in shared mode, and that both directions fault in split mode after the owner touched the page. Fault builds check the abort class, access direction, fault status, faulting PC and address before signaling success. The checker is linked only into these test images. All nine cases passed under QEMU TCG, HVF and 9vz. The benchmark itself retains the original stop-on-fault policy.

## Proof and architecture boundary

[SPARK](pages.adb) builds all three translation levels and selects page permissions. Each root consumes three 4 KiB pages. The experiment reserves six pages in every image for identical placement. Shared initializes just the first three. GNATprove discharged 37 checks on the [contracts](pages.ads), including flag properties and initialization of all 1,536 entries according to Descriptor. The correspondence between Descriptor, the linker layout and [Arm's translation rules](https://developer.arm.com/-/media/Arm%20Developer%20Community/PDF/Learn%20the%20Architecture/LearnTheArchitecture-MemoryManagement-101811_0100_00_en.pdf) remains a review and test obligation.

[Assembly](enable.S) checks the load range, calls the builder before activation, sets the translation and cache controls, and invalidates stale translations at boot. See the generated [builder](../build/mmu/split/probe.dis#L307), [activation](../build/mmu/split/probe.dis#L263) and [eight extra restore instructions](../build/mmu/split/probe.dis#L86).

No pager is needed for these fixed mappings. A future EL0 pager can decide which authorized frame backs a fault. Keel must validate the mapping rights and lifetime and manage translation invalidation. The current static mappings have no replacement, revocation or ASID reuse. The trusted test exit, masked interrupts and lack of device isolation still preclude running hostile code.

## Reproduce

From keel-spark with the [probe toolchain](../README.md#reproduce-on-apple-silicon) available, run

```sh
./mmu/prove.sh
./mmu/access.sh
python3 -B -m mmu.check tcg
python3 -B -m mmu.check hvf
python3 -B -m mmu.check vz
python3 -B -m mmu.bench tcg --pairs 1
python3 -B -m mmu.bench hvf
python3 -B -m mmu.bench vz
```

Use `./mmu/build.sh` in place of the first command to build without proof. TCG independently checks the short exception trace in all three modes. The VZ runs require the signed 9vz launcher.
