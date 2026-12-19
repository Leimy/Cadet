# Four servers, one donated budget

The client calls the mux. The mux tail-calls the compiler, the compiler tail-calls the optimizer and the optimizer tail-calls the code generator. The generator can reply directly to the client. Every stage spends from the same grant.

**Canceling this call takes constant work with respect to the number of forwards.** A valid cancellation used the same 253 guest instructions at all four depths on the single-CPU prototype. Forwarding through N stages still costs O(N) in total.

## What moves

The [call record](donation.ads) owns one credit book, one current holder and one phase. The book's epoch doubles as the ticket generation for this single outstanding call. The holder and generation together determine who can reply, spend and forward. Each forward changes the holder after Keel checks the target capability and charges the previous interval. The [move](donation.adb) preserves the entire book and removes the old holder's authority. This is affine use. One actor may exercise the right, and cancellation can discard it.

A blocked client keeps an independent cancellation right. In this test, a callback thread on a separate stack in the client's address space holds that right. The [dispatcher](pipeline.adb) handles a timer interruption while a server is running.

1. Save the interrupted frame and charge its execution to the shared grant. Suspend the server and dispatch the callback.
2. The callback tries an incorrect generation and a wrong slot before issuing its valid cancel syscall. Its time is measured separately. It can cancel even at zero remaining donated ticks.
3. [Close](donation.adb#L16) checks the caller's authority and generation and invokes [Credit.Revoke](../budget/credit.adb) once. It refunds unused ticks, advances the epoch and marks the call canceled. Keel wakes the client directly. No intermediate server runs or receives a cancellation message.

A reply that commits first also closes the grant. A later cancellation cannot retract it. This extends the [two-client tail call](../tail/README.md). Reading or copying the numeric ticket alone conveys no rights.

## Guest experiments

The [EL0 stubs](user.S) use five address spaces on one vCPU. Each adds a distinct power of two to the payload. The chosen final stage runs a summation loop. The host checks the interrupted PC, the accumulated payload, every stage's charge, the sum of those charges, the final epoch and the balance. The client starts with 250 ms. For cancellation it asks for a callback after 2 ms of cumulative service. Each forward subtracts elapsed service from the remaining timer interval.

| Case | Expected outcome |
|---|---|
| mux, compiler, optimizer, generator | IRQ in the selected stage. Return cancellation to the client and refund unused credit. |
| reply | Full chain without interruption. The generator replies directly with `0x200000100caed`. |
| late | After the client observes cancellation, let the generator finish on separate diagnostic time. Charging and replying against the old call both fail. |
| empty | Lend only 2 ms from the pool. Cancel at exhaustion with zero ticks to refund. |

The [TCG checker](check.py) follows each exception return against the linked disassembly. The shared [boot code](../mux/entry.S) names the client, compiler, optimizer and generator frames client_a, client_b, worker_a and worker_b respectively. The unused cleaner frame points to a trap. Only the late diagnostic resumes the canceled generator.

## Instruction counts and timing

[Instruction trace results](../build/pipeline/steps.log) use QEMU TCG with one guest instruction per translation block and instruction-counted time. The checker compares addresses, opcodes and disassembly for the whole successful cancellation from the EL1 synchronous vector through ERET. It also verifies exactly one call to the close operation and one to revoke. Compare the [mux path](../build/pipeline/mux.path) and [generator path](../build/pipeline/generator.path). Both enter [Close](../build/pipeline/generator.path#L116) and [Revoke](../build/pipeline/generator.path#L150) at the same points.

The preceding [IRQ path](../build/pipeline/generator.irq) uses 273 or 277 instructions from interrupt vector to callback dispatch. The extra four instructions check the second allowed PC range in the test harness. The checker compares all remaining instructions across depths. These counts exclude callback userspace and its two rejected syscalls.

[QEMU HVF on Apple silicon](../build/pipeline/hvf.log), median of 31 boots per image. Counter samples are taken at dispatcher entry. The acknowledgement is the client's immediate next syscall.

| Interrupted stage | Prior forwards | Valid cancel to client acknowledgement | IRQ to client acknowledgement |
|---|---:|---:|---:|
| Mux | 0 | 2 ticks | 9 ticks |
| Compiler | 1 | 2 ticks | 9 ticks |
| Optimizer | 2 | 2 ticks | 9 ticks |
| Generator | 3 | 2 ticks | 9 ticks |

At 24 MHz those medians are about 83 ns and 375 ns. The longer interval includes the callback and both rejected requests. The generator cancellation spent about 2 ms and refunded about 248 ms. The full successful computation spent 7.518 ms. Timer delivery can overshoot, and accounting caps a charge at the available grant. Fixed work as a function of chain depth gives no hard real-time bound.

## Verification and limits

[GNATprove](../build/pipeline/proof.log) discharged 133 checks across the project. Contracts cover exclusive transfer, conservation, refusal of stale spending, refund on closure, unchanged terminal records and direct client wakeup without editing server frames. Assembly, interrupts and execution time are outside those proofs.

The [TLA+ model](model/Pipeline.tla) explores 63 distinct states with four stages and six abstract ticks. It allows cancellation on either side of each move and at exhaustion. Progress assumes weak fairness of the bounded next action. [Negative checks](../build/pipeline/tlc.log) require counterexamples for copied rights, credit reset on forward, post-cancel spending and a late second outcome. Post-cancel spending can preserve the total by stealing from the refund. The model also freezes the amount spent at closure.

This probe assumes one call, ready destinations, a fixed route and a serialized dispatcher. The depth counters and per-stage samples are test instrumentation. The callback and late diagnostic have separately measured, uncapped time. The canceled frame stays parked by default. Cancellation closes the call and its funding. It cannot reverse prior side effects or clean up arbitrary server resources. A multicore design must serialize the winning transition, stop a remote runner and settle its final charge before reusing or refunding the grant. That synchronization latency is unmeasured.

## Reproduce

From keel-spark with the [toolchain](../README.md#reproduce-on-apple-silicon) and cached TLC or JAVA and TLA_JAR set, run

```sh
./pipeline/prove.sh
./pipeline/model/check.sh
python3 pipeline/check.py tcg
python3 pipeline/check.py steps
python3 pipeline/check.py hvf --runs 31
```

Use `./pipeline/build.sh` for images alone. The steps mode uses QEMU's one-insn-per-tb TCG option. The linked [dispatcher](../build/pipeline/generator.dis#L986) and [generated close operation](../build/pipeline/generator.dis#L887) are available alongside the images.

The [fork/join experiment](../forkjoin/README.md) divides the donation among four live workers and tests cancellation when two have already returned their results.
