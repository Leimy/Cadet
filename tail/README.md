# An interprocess tail call

**Cancel the call by its identity, even after the reply right moves.** The mux can hand a request to the compiler and immediately receive another one. A retains a separate cancellation right throughout. B can run on the same mux without inheriting any responsibility for A.

Use this when the mux has finished its part of the protocol. If the mux still needs to transform or validate the result, use [nested IPC with a funded return](../delivery/README.md).

## The operation

In this probe the mux issues `tail_call_and_receive(target_slot, reply_ticket, payload)`. The compiler is already available. Keel checks the target slot, the ticket generation and the identity of the current holder. A failed move leaves the right in place. A successful move hands the request and its one reply right to the compiler in one serialized transition. The mux's next userspace instruction sees B's request. There is no inner ticket, suspended mux call to unwind or mux return budget for A.

| Event | A's call | B's call |
|---|---|---|
| A calls the mux | Mux holds 2 | Vacant |
| Mux tail-calls the compiler | Compiler holds 2 | Vacant |
| Mux accepts B | Compiler holds 2 | Mux holds 3 |
| A's callback cancels 2 | Canceled | Mux holds 3 |
| Compiler tries 2 | Rejected | Mux holds 3 |
| Mux replies on 3 | Canceled | Replied |

If the compiler replies first, A gets the value directly and the callback loses. Either terminal state consumes the right. Cancellation cannot undo computation or side effects already performed by a server.

[Replies](replies.ads) uses one fixed cell per client. The low ticket bit indexes it and the rest identify the generation. Reopening A advances 2 to 4 and wrap is refused. The numeric ticket alone carries no authority. [Apply](replies.adb) checks the running actor against the holder or the separately scoped cancellation grant. This is a constant-size lookup with no delegation chain. A single dispatcher serializes it on one CPU. Multiple CPUs would need a common atomic commit point for checking the generation, changing the holder or closing the call, and arranging the wakeup.

## EL0 experiment

The [five actors](user.S) run in separate address spaces. A blocks in its call, so a preauthorized callback in a fifth address space exercises A's cancel right. It knows ticket 2 in this fixture. The compiler computes the result and yields before submitting it. The mux receives B, then a 2 ms virtual timer interrupts B's summation loop. Only now does the harness schedule the contenders.

- **Reply** runs the compiler first. The [exception trace](../build/tail/reply.log#L50) goes from the compiler to A with no intervening mux execution. The callback's subsequent cancellation fails.
- **Cancel** runs the callback first. A wakes with cancellation. The compiler gets no further execution.
- **Late** also cancels first, then deliberately schedules the compiler on separate test time. Its attempted late reply [fails before B resumes](../build/tail/late.log#L71).

The guest also tries an invalid delegation target, a retained mux ticket, the compiler answering B, and the callback canceling B or using the wrong slot. Keel compares all 34 saved mux words before resumption. The mux checks B's private stack. The [host](check.py) verifies the partial sum using the interrupted instruction and remaining counter, the final value, balances and, under TCG, the entire exception return sequence.

## Measurements

[QEMU HVF on Apple silicon](../build/tail/hvf.log), 31 boots per schedule. Medians use guest counter samples at dispatcher entry.

| Schedule | IRQ to winning syscall | Mux pause | B charged during pause |
|---|---:|---:|---:|
| Reply then cancellation | 0.208 µs | 0.708 µs | 0 ticks |
| Cancellation alone | 0.375 µs | 0.458 µs | 0 ticks |
| Cancellation then late reply | 0.333 µs | 0.708 µs | 0 ticks |

The pause includes failed test syscalls, A's acknowledgement and any attempt by the loser. These timings measure that scripted sequence. They do not isolate tail-call latency. All 93 HVF guests and [three TCG guests](../build/tail/tcg.log) returned B's expected `0x20000010000b0`.

The [dispatcher](tail.adb) bills A for forwarding and normal compiler execution, and B for mux work servicing B. Control and late-test execution are measured separately without a budget cap. The experiment uses fixed actors, a ready compiler and scripted scheduling. An unavailable target, general receive queues, bounded cleanup and automatic stop of running work on another CPU remain open. Only the reply right moves here. General capability transfer and Go-style channels are separate facilities.

## Verification

[GNATprove](../build/tail/proof.log) discharged 100 checks across the project. The [contracts](tail.ads) protect B's frame, mux frame, ticket and balance during contention, and protect A from a late attempt. [Reply contracts](replies.ads) cover exclusivity after transfer, generation checks and preservation on denial. The assembly and device timing are outside these proofs.

The separate [TLA+ model](model/Tail.tla) explores 21 distinct states including cancellation before the move, both completion orders, B's progress and one reuse of A's slot. Progress assumes weak fairness of the finite transition system. The checker requires counterexamples for copying the right, canceling the active mux request, accepting an old generation and allowing a second completion. In the [stale reply trace](../build/tail/model/IgnoreEpoch.log) the same compiler receives a new call from A and successfully submits the previous ticket when generation checking is disabled.

## Reproduce

From keel-spark with the [toolchain](../README.md#reproduce-on-apple-silicon) and cached TLC or JAVA and TLA_JAR set, run

```sh
./tail/prove.sh
./tail/model/check.sh
python3 tail/check.py tcg
python3 tail/check.py hvf --runs 31
```

For images alone run `./tail/build.sh`. Read the generated [reply operation](../build/tail/late.dis#L746), [dispatcher](../build/tail/late.dis#L846) and [mux continuation](../build/tail/late.dis#L1344).

The [four-server chain](../pipeline/README.md) carries one donated grant alongside the reply right and compares cancellation at every stage.
