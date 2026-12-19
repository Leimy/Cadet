# Funding the mux after the compiler has replied

The compiler has finished. The client is still blocked. The only actor that can finish the reply is the mux, and its reserve just ran out.

In this [extension of the relay probe](../relay/README.md), a third payer C resumes the mux twice on the same call. A receives the expected value `0xffdb7ffffa7f3510`. The compiler starts once, resumes once on B's time during compilation, and never runs again after submitting its result.

## Where the result lives

1. A calls the mux on ticket 2. The mux calls the compiler on ticket 3. A supplies a 5 ms compiler grant and a separate 10 ms reserve for forwarding and returning through the mux.
2. An IRQ stops the compiler. B funds the remainder as in the relay probe. The compiler replies once, consuming ticket 3. Keel transfers the result into the mux's saved X0.
3. The mux keeps the raw result in X20 and on its private stack alongside ticket 2. It starts a fixed amount of return work. A second IRQ consumes the rest of A's mux reserve. The mux is now parked mid-loop. Only the outer ticket remains live.
4. C can lend a bounded amount to this parked mux through slot 3 and the current generation. This schedules the saved mux frame. Unspent time returns to C when the grant closes. A second exhaustion advances the generation, so the previous offer cannot be replayed.
5. The mux finishes the transformation and replies directly to A with ticket 2. Alternatively, C has a separate cancellation right on slot 2. While parked, that right can close ticket 2 with zero mux time and wake A with cancellation.

The mux needs real CPU time here. Forwarding the raw compiler result would skip the mux's transformation. [Userspace](user.S) sums 50,331,648 integers in the compiler stub and another 134,217,728 in the mux, then complements the result. A independently computes the expected word in constant time. The guest compares all 34 saved mux words before each resumption. The copy in EL1 is a diagnostic. Execution continues from the live frame and stack. Losing the mux's memory would lose this continuation.

The [trace with two stops](../build/delivery/short.log#L57) follows the actual exception returns. Compare the [generated dispatcher](../build/delivery/short.dis#L1445), [mux code](../build/delivery/short.dis#L2117) and [sponsor code](../build/delivery/short.dis#L2187).

## Observations on Apple silicon

Medians in ms from [11 single-vCPU QEMU HVF boots per case](../build/delivery/hvf.log). C's mux column measures time billed against the new grant or grants. The separate control interval measures how long the mux stayed parked while C ran.

| C's action | Client blocked | B's compiler time | Mux parked | C's mux time | Outcome |
|---|---:|---:|---:|---:|---|
| Fund immediately | 41.433 | 6.296 | 0.0006 | 20.141 | Reply |
| Wait 25 ms, then fund | 66.416 | 6.293 | 25.0006 | 20.121 | Reply |
| Lend 5 ms, then fund again | 41.437 | 6.298 | 0.0008 | 20.134 | Reply |
| Wait 25 ms, then cancel | 46.295 | 6.293 | 25.0006 | 0 | Canceled |

The client spends no CPU ticks for waiting. Its donations do pay for work performed by others. While parked, the mux spends zero and the compiler accounts remain frozen. C has a one-second lending pool and offers at most 500 ms at a time. C busy-waits for the deliberate delay on separately measured, uncapped control time. A production supervisor would need its own scheduled, bounded time and a timer wakeup.

These are end-to-end workload intervals. Guest counter deltas include dispatch and interrupt latency. Charges saturate at the grant and the test requires IRQs inside the fixed loops. This is a scripted five-actor probe with one outstanding request. It measures neither bare IPC overhead nor a hard deadline guarantee.

## What should a blocked receive mean?

**Keep the wait, expose the reason, make intervention explicit.** The chain of dependencies can change during a single call.

- Before the inner reply, A waits on the mux and the mux waits on the compiler. An authorized sponsor can help by running the compiler.
- Once ticket 3 closes, the dependency ends at the mux. The compiler can disappear. A generic donation that still targets the compiler wastes time.
- For a receive from one known producer, exhaustion can be temporary. Let a supervisor observe the stalled dependency through a scoped right, then wait for replenishment, fund a bounded slice, or cancel at a deadline. Give the observation a generation so stale decisions fail. Keep cancellation independent of the exhausted party.
- For a receive from any of several senders, one empty budget says little. Leave the receive open to the other senders. Never let an arbitrary sender acquire the receiver's CPU time by claiming to be the one it needs.
- If a message is already committed to a queue, delivery can proceed without the sender. If the receiver itself has no credit, data readiness and eligibility to run are separate. If no transformation is needed, a future explicit reply delegation could bypass the mux entirely.

Keel can enforce tickets, grants, generation checks and a single winning completion. Userspace can choose reserves, deadlines, sponsor limits and which dependencies to follow. A cycle of actors all waiting on one another needs a change to the wait graph. Adding credit alone cannot wake any of them. The generic receive, supervision and delegation interfaces above are design proposals.

## Checks and limits

[GNATprove](../build/delivery/proof.log) discharged 130 checks across the project. The [SPARK contracts](delivery.ads) cover grant conservation, an unchanged compiler frame and ledger after the inner reply, no further compiler dispatch, preservation of the parked mux and zero new spending during its wait. [Close](delivery.adb) checks the actor, operation and live ticket independently of the original reserve. The assembly, preinstalled rights and device timing are outside the proof.

The [host harness](check.py) checks the result, balances, timing and resumption PCs. In [TCG](../build/delivery/tcg.log) it also checks every ERET against the disassembly and each IRQ's saved PC. The guest exercises a forged reply, a wrong cancellation ticket, a wrong funding slot, an overdraw, a stale offer and reuse of the consumed inner ticket.

The [TLA+ model](model/Delivery.tla) begins at mux exhaustion. It explores 33 distinct states with three units of work and four credits. It also allows cancellation just after funding, a race beyond the scripted guest. With weak fairness for runnable work and for funding or cancellation while continuously possible, the client eventually gets one outcome. With only runnable work guaranteed, [TLC leaves the mux parked forever](../build/delivery/model/Unsupervised.log) after two small grants. The checker also requires counterexamples when recomputation, a late second outcome or stale funding is enabled. The model is separate from the SPARK proof.

## Reproduce

From keel-spark with the [toolchain](../README.md#reproduce-on-apple-silicon) and cached TLC or JAVA and TLA_JAR set, run

```sh
./delivery/prove.sh
./delivery/model/check.sh
python3 delivery/check.py tcg
python3 delivery/check.py hvf --runs 11
```

Use `./delivery/build.sh` for the four images without running GNATprove.

The [tail-call experiment](../tail/README.md) tests the case where the mux has no remaining return work. It transfers the reply right and begins serving another client before the original call resolves.
