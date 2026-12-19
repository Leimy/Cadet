# Keel · First synchronous IPC

18 December 2026 · AArch64, one CPU, two EL0 contexts, one scheduling context

The [client](user.S) passes a 64-bit word, starting with `0x7ff800000000cafe`. The passive server complements every bit and replies. The next request resumes the server immediately after its reply instruction. Both threads check separate stack data, register sentinels, condition flags and ticket progression.

## Follow the switch

[Assembly](entry.S) installs two zeroed 272-byte frames with different entry PCs and 4 KiB user stacks. While EL0 runs, SP_EL1 points just past the active frame. Exception entry saves X0–X30, SP_EL0, ELR_EL1 and SPSR_EL1 directly into that frame. Assembly moves to a separate kernel stack before calling SPARK. The kernel never copies the entire frame to switch contexts.

[Dispatch and Transfer](rendezvous.adb) choose the owner, validate the operation and deliver X0 and X1. Assembly accepts only frame offsets 0 and 272 for restore. It installs the chosen stack pointer, return PC, processor state and registers. ERET resumes the selected EL0 context. See [Arm's exception model](https://developer.arm.com/-/media/Arm%20Developer%20Community/PDF/Learn%20the%20Architecture/Exception%20model.pdf).

| SVC #0 | X8 | X1 input | X0 input | Result |
| --- | ---: | --- | --- | --- |
| Call | 1 | Client slot 1 | Request | Server receives request and fresh ticket |
| Reply and wait | 2 | Pending ticket | Reply | Client receives reply and matching ticket |
| Rejection | Any invalid combination | | | Same context resumes with X0 and X1 zero |

Only the client owns the static call slot. Only the running server may reply to the pending call. A ticket correlates a reply within one lifetime. There is no dynamic capability table or slot recycling yet. The harness reserves SVC #1 for the client's final exit after the expected number of completed calls.

The [checked trace](../build/ipc/trace.log) for two calls visits the following EL0 destinations.

```text
client → denied → server → received → resumed → stale → received
```

The initial invalid slot returns to the client. During the second call the server tries the first ticket again. The server retains control until it supplies ticket 2. [The trace checker](check.py) compares return addresses with symbols from the linked guest.

## Budget and proof

The [existing in-place transition](../inout/keel-in_place.adb) transfers the same balance to the server on call and back on reply. Start assigns 2^40 ticks for the test. On each trap SPARK subtracts the elapsed virtual-counter ticks since the preceding sample, saturating at zero. Rejected operations consume elapsed time too. This includes kernel overhead and may include VM descheduling. Exhaustion parks the probe. Interrupts are masked, so an uncooperative server can run until its next trap.

GNATprove discharged 31 checks across the [IPC contracts](rendezvous.ads), Keel and Keel.In_Place. These include the charge equation, owner change exactly when allowed on a funded syscall, preservation of both frames outside X0/X1, and halt on depletion. The proof assumes serial execution, valid input frames and the assembly boundary. In disposable TCG builds, forcing a full budget of elapsed time stopped the first trap and clearing X30 on restore triggered the client's BRK. Neither reached successful shutdown.

The MMU is off. Both callers are trusted and share memory with the kernel. FP/SIMD access traps. This measures integer IPC within a single address space. The next isolation experiment needs page permissions before the kernel can rely on private frames or enforce capability ownership against hostile callers.

## Reproduce

From keel-spark with the [toolchain](../README.md#reproduce-on-apple-silicon) available, run

```sh
./ipc/prove.sh
python3 -B run.py tcg --ipc --bench
python3 -B run.py hvf --ipc --bench
python3 -B run.py vz --ipc --bench
```

Use `./ipc/build.sh` to build without proof. Omit `--bench` for the short image. The TCG short run checks the exception trace. See [assembly entry](../build/ipc/probe.dis#L48), [Transfer](../build/ipc/probe.dis#L345), [Dispatch](../build/ipc/probe.dis#L425) and [Step](../build/ipc/probe.dis#L488).

| Engine | Median time for 999,998 extra rounds | Estimate per call and reply |
| --- | ---: | ---: |
| Apple Virtualization via 9vz | 71.83 ms | 71.83 ns |
| QEMU HVF | 72.53 ms | 72.53 ns |
| QEMU TCG | 1276.42 ms | 1276.42 ns |

Five paired boots alternate order between two and one million rounds after a warm-up. Both images include the same two rejection tests. Each additional round includes two SVCs, two frame switches, two ERETs, accounting, payload transformation, loop and checks. Host timing includes launch variability. Small differences between the hardware engines are within the noise of this experiment.

The assembly from lower_sync through ERET occupies 228 bytes (57 instructions, two skipped on the client return), including 34 register-pair saves and restores. This excludes the vector branch, bootstrap and terminal paths. The linked SPARK functions Transfer, Dispatch, Step and Start occupy 248, 240, 160 and 48 bytes respectively. These sizes include rejection and harness paths.

See [debugging design](../DEBUGGING.md) for proposed fault handling.
