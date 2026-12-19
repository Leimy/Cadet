# Canceling a fork after two of four workers finish

The client lends four workers 25 ms each. Workers 4 and 3 finish and return their unused shares immediately. A timer interrupts worker 2, while worker 1 has already started and yielded. The client cancels through a callback in its own address space. It receives one cancellation and no partial results.

**The halfway run returned about 97.97 ms out of 100 ms.** The kernel settles completed slices as it goes. Cancellation only needs the group's remaining balance.

## Accounting

The [group record](group_budget.ads) holds one credit book, a count of accepted completions, the number of workers and the outcome. The direct account contains all outstanding credit. A worker's slice limits how much of that account it may spend. Counting a slice as additional funds would double the donation.

While active, two equations hold in the fixture.

    original grant = spent + returned to client + outstanding
    outstanding    = sum of unused shares of unfinished workers

The [host checker](check.py) reconstructs both refunds from the individual charges at each boot. The [model](model/ForkJoin.tla) checks the outstanding balance at every transition.

- **Charge** debits the running worker's slice and the aggregate outstanding balance, increasing spent once.
- **Complete** consumes one worker's completion right. It stages one result, credits the client's root account immediately and removes that amount from outstanding. The final completion closes the group and publishes the result vector. The client combines it in worker order in EL0.
- **Cancel** checks the client's slot and the group epoch, closes the group and returns just the outstanding amount. Epoch advancement invalidates every unfinished slice. Completed workers have already been settled. Their staged results stay private and are never delivered on cancellation.

[Cancel](group_budget.adb#L32) has no worker array argument or global state. The [dispatcher](forkjoin.adb#L149) selects the group directly. No worker frames or staged results are cleared on cancellation. Every future attempt to run, charge or complete must check the active group and generation. In this fixture each worker's identity selects its own slice. Only the client callback holds the cancellation selector.

## What ran

The [EL0 stubs](user.S) run under five address spaces on one vCPU. The client admits the whole group, then each worker does a little work and yields. Resuming in reverse order exercises result placement independently of completion order. The [halfway trace](../build/forkjoin/half.log#L36) shows three resumptions, the IRQ, two refused cancellation attempts and the successful return to the client. The callback tests a wrong epoch and a wrong capability slot first.

Medians in ms from [31 HVF boots per case](../build/forkjoin/hvf.log) on Apple silicon. These are independent column medians. The harness checks tick-exact equality on every boot before computing medians.

| Completed out of four | Spent | Returned on completion | Returned on cancel | Total returned |
|---|---:|---:|---:|---:|
| 0 | 2.0008 | 0 | 97.9992 | 97.9992 |
| 1 | 2.0160 | 24.9847 | 72.9993 | 97.9840 |
| 2 | 2.0308 | 49.9697 | 47.9995 | 97.9692 |
| 3 | 2.0457 | 74.9546 | 22.9997 | 97.9543 |
| 4, successful join | 0.0603 | 99.9397 | 0 | 99.9397 |

The success case has four short jobs. Cancellation cases deliberately give the interrupted worker a longer loop. The test callback runs after about 2 ms of that loop. Its control time and the adversarial probes are separately measured and uncapped.

The ten images cover widths 1 through 4, cancellation after 0 through 3 completions, a successful join and both late operations. In **late**, the interrupted worker gets separate test time after cancellation. Its old grant cannot pay for more work and the stale completion fails. In **lost**, the client tries to cancel after a successful join and fails. Both successful joins returned `0x7802e547e`.

## Cost and boundaries

[Instruction tracing](../build/forkjoin/steps.log) compared the entire valid cancel syscall from the EL1 exception vector through ERET. All seven cancellation schedules followed the same 243 instructions. Compare the [one-worker trace](../build/forkjoin/one.path) with the [halfway trace](../build/forkjoin/half.path#L113). They each call [Credit.Revoke](../build/forkjoin/half.path#L142) once. The preceding interrupt took 299 or 303 instructions, depending on the interrupted PC range checked by the shared test harness.

The valid cancel to client acknowledgement took a median two 24 MHz guest ticks (about 83 ns). IRQ to acknowledgement took nine ticks (375 ns), including both refused calls. Samples come from dispatcher entry. Timer delivery and VM scheduling can vary.

The O(1) result applies to closing a quiescent group and refunding its outstanding credit. Here the IRQ stops and charges the only running worker before the callback runs. Fork setup, publication of an N-element result vector and eventual reclamation of N records can each cost O(N). This fixture uses fixed storage and one group per boot. Production reuse must preserve epoch uniqueness. A multicore implementation would have to settle in-flight execution on other CPUs before making that credit spendable again. The trace gives no latency bound for that synchronization. Cancellation cannot roll back external side effects.

## Verification

[GNATprove](../build/forkjoin/proof.log) discharged 155 checks across the project. Contracts cover budget conservation during active dispatch, completion and refund, refusal after closure, untouched child records and frames on cancellation, and direct client wakeup. Device timing and assembly are outside these proofs.

The [TLA+ model](model/ForkJoin.tla) explores 1,527 distinct states with four workers and two abstract ticks per share, arbitrary completion order and cancellation between steps. Progress assumes weak fairness of the finite system. [Negative checks](../build/forkjoin/tlc.log) require counterexamples for double refunds, a second wakeup, stale spending and an early join. The model is separate from the SPARK implementation.

## Reproduce

From keel-spark with the [toolchain](../README.md#reproduce-on-apple-silicon) and cached TLC or JAVA and TLA_JAR set, run

```sh
./forkjoin/prove.sh
./forkjoin/model/check.sh
python3 forkjoin/check.py tcg
python3 forkjoin/check.py steps
python3 forkjoin/check.py hvf --runs 31
```

For images alone run `./forkjoin/build.sh`. Inspect the generated [completion](../build/forkjoin/half.dis#L851), [cancellation](../build/forkjoin/half.dis#L947) and [dispatcher](../build/forkjoin/half.dis#L1020).

The [next experiment](../quorum/README.md) moves the join decision into userspace. It also boots a second CPU to test cancellation while a remote worker is running.
