# Canceling an urgent waiter during inherited execution

**Withdrawal takes effect at the slot claim. Changing what CPU 0 runs takes an interrupt and a userspace decision.** These are distinct events. CPU 3 can confirm cancellation without waiting for CPU 0 to switch jobs.

In the [four-CPU guest](README.md) the compiler on CPU 0 is processing CPU 1's background build. Both CPU 2 and CPU 3 have pending requests. CPU 3 is the editor. A medium-priority job competes with the compiler on CPU 0. The scheduler has already chosen to continue the build due to an urgent waiter.

## The protocol

1. The [CPU 3 cancellation continuation](user.S#L190) uses its local selector 5 and ticket 1. It also tries the funding selector, a wrong ticket and a duplicate cancellation. Only the authorized first withdrawal succeeds.
2. [CPU 3](entry.S#L107) changes the slot from queued to withdrawing with an exclusive load and conditional store. [CPU 0](entry.S#L232) must claim queued to bound before first dispatch. Only one transition can win. Resuming an interrupted call requires the bound slot and the same owner. The earlier snapshot is advisory.
3. CPU 3 orders publication before sending SGI 1 to CPU 0. It [refunds the queued grant](dispatch.adb#L19) and wakes the caller once. CPU 0 can already see that the request has left the ready set while the refund is in progress.
4. The [CPU 0 interrupt handler](entry.S#L343) saves the compiler frame and charges elapsed ticks to the build through the same path as a timer stop. Even the work between withdrawal and interrupt delivery belongs to CPU 1. The interrupt supplies no rank or replacement payer.
5. The [EL0 scheduler](user.S#L56) reads the outstanding calls again. In both cases it observes mask 3 (clients 1 and 2) and owner 1. It recomputes the compiler's rank from the live dependencies and chooses a job.

The only difference between these two guest images is the urgent mask in the second EL0 instruction. The kernel has no representation of which callers are urgent.

| Case | Urgent before cancellation | CPU 0 after interruption | Subsequent dispatches |
|---|---|---|---|
| [Drop](../build/inversion/drop.log) | 3 | Medium job | Finish build, serve 2 |
| [Retain](../build/inversion/retain.log) | 2 and 3 | Resume build | Serve 2, run medium job |

The dispatch orders are `111412` and `111124`. Each starts with three build slices, ending at a voluntary yield, a timer IRQ and the interprocessor interrupt. No call from CPU 3 reaches the compiler. Its entire 250 ms reservation is returned, with zero charged and one wake. The actor finishes with the correct running sum in both cases.

## Measured latency

The [harness](check.fnl) measures guest virtual counter time from entry to CPU 3's successful cancel syscall. All columns are microseconds. Columns through dispatch are medians. The last column is the largest observed time to dispatch. Independent medians should not be added.

| Engine | Case | Boots | Slot claimed | CPU 0 IRQ | Scheduler in EL0 | Next dispatch | Maximum |
|---|---|---:|---:|---:|---:|---:|---:|
| [HVF](../build/inversion/hvf-epoch.log) | Drop | 24 | 0.042 | 4.375 | 4.500 | 4.729 | 17.542 |
| HVF | Retain | 24 | 0.042 | 4.354 | 4.500 | 4.708 | 8.667 |
| [TCG](../build/inversion/tcg-epoch.log) | Drop | 6 | 13.504 | 22.000 | 77.000 | 104.000 | 122.000 |
| TCG | Retain | 6 | 13.000 | 22.504 | 81.504 | 98.000 | 104.000 |

The timestamps sample the saved trap, the successful store, the saved IRQ frame, the scheduler just before requesting its new snapshot and the start of the next charged interval. HVF's 24 MHz counter resolves roughly 42 ns per tick. Host scheduling, emulation and interrupt masking can delay dispatch. The test establishes no hard upper bound.

The fixture releases the cancellation continuation at the third dispatch and waits about 61 µs on CPU 3 before the probes. CPU 0 keeps computing without polling. Each run checks that the interrupted PC lies in the sum loop, the loop counter progressed since the timer IRQ, and the original build paid for exactly its measured intervals. TCG traces also check the two IRQs on CPU 0, the extra resumption, and the absence of a third compiler request.

## Proof and limits

[GNATprove](../build/inversion/proof.log) discharged 117 checks in the project. The [withdrawal contract](dispatch.ads#L35) assumes exclusive ownership of a queued loan. It covers identity and ticket validation, a full refund, unchanged spending and a single wake. The proof excludes the assembly arbitration, interrupt controller and scheduler.

The [TLA+ model](model/Withdrawal.tla) explored 46 distinct states. It separates withdrawal, refund, continued execution, interrupt delivery and decision. It also explores the build finishing first and the two claims racing. [Injected faults](../build/inversion/tlc.log) caught a stale boost, dropping a still-needed boost, accepting a withdrawn call and refunding twice.

These two cases require delivery during the live build. The [delayed interrupt cases](EPOCHS.md) use execution epochs to acknowledge stale notifications during a later request. The guest still uses one-shot call slots. Canceling an already accepted request requires a separate stop protocol.

If Cadet needs synchronous confirmation that a boost has ended, the scheduler could acknowledge a particular change after refreshing its decision. Waiting for that acknowledgement would add a cross-CPU round trip. The current cancel result confirms withdrawal only.

Use the [reproduction commands](README.md#reproduce) to rebuild, prove, run both models and exercise all eight images.
