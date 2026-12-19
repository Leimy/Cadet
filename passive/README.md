# Two callers, one dormant actor

**The accepted call pays until the actor replies or stops.** A waiting caller has reserved credit. It gives the kernel permission to spend that credit on its own request only. It grants no right to finish somebody else's computation.

Here dormant means an already provisioned actor waiting to receive. The first call enters the actor once. Later calls resume the same private stack and registers at the instruction following reply-and-receive. [Creating an actor](../duplex/ACTORS.md) is a separate operation.

## How the race works

This AArch64 guest boots two CPUs once. Each has a private EL1 stack, a client frame and a [SPARK account](passive.ads). The clients and the actor run in three separate EL0 address spaces. The actor owns one saved execution frame and no scheduling budget. A grant here is a bounded number of timer ticks with a single owner. There are no priority or replenishment parameters yet.

1. **Offer.** Both clients invoke slot 1. A offers its own scheduling context through slot 2, B through slot 3. Each first tries the other's selector and checks rejection. The [local account](passive.adb) moves the grant from available to held. The message stays in the blocked caller's frame.
2. **Claim.** Both CPUs attempt to change the actor's [generation and state](entry.S#L197) from dormant to running for their client. The first successful conditional store determines the order. Neither the size of the grant nor a global lock participates. Only that CPU may touch the actor frame. It installs the message and a reply token containing the generation and caller ID, arms its timer and enters EL0.
3. **Reply and receive.** The trap saves the actor frame. The kernel checks the token, charges elapsed ticks against the running grant, refunds the remainder and writes the client's reply. A [release store](entry.S#L291) publishes the saved frame to the other CPU. The waiter's acquire load permits it to resume the actor on its own CPU with a new message, reply token and timer. The second reply returns the actor to dormant in the next generation.
4. **Timer interrupt.** The kernel records the full grant as spent and parks the interrupted actor. The active caller receives `Expired`. Any waiting caller gets `Busy` and its full grant back. A reply already delivered stays delivered. The guest ends with the interrupted frame quarantined. A supervisor would need explicit authority to recover or [refuel](../refuel/README.md) that work.

The crucial boundary is the actor's **receive point**. When the timer interrupts a handler halfway through a mutation, its registers and stack still describe the old request. Substituting a waiting scheduling context there would let the first caller spend the second caller's credit.

## What ran

The [EL0 program](user.S) checks an ordered sequence number in a register and on the actor's stack, verifies each reply token and checks the result of summing integers. A offers 20 ms, B offers 40 ms. Each starts with 10 seconds available. The normal workload sums 1,024 terms for A and 2,048 for B. The swapped workload exchanges the work and leaves both grants alone. The [harness](check.py) checks that the five images are identical outside the EL0 code page.

Stress results on this Mac, 18 December 2026. Each boot ran 2,048 pairs. A test gate targets a common counter tick. Each group of four forces A first once, B first once and leaves two orders open. First wins below count only the unforced half.

| Engine | Longer job | Pairs | A first | B first | A charged µs | B charged µs |
|---|---|---:|---:|---:|---:|---:|
| [HVF](../build/passive/hvf.log) | B | 24,576 | 6,297 | 5,991 | 0.344 | 0.580 |
| HVF | A | 24,576 | 6,338 | 5,950 | 0.576 | 0.336 |
| [TCG](../build/passive/tcg.log) | B | 8,192 | 2,023 | 2,073 | 4.613 | 5.800 |
| TCG | A | 8,192 | 2,016 | 2,080 | 5.617 | 5.224 |

Across 65,536 pairs, both clients received one reply each and every account balanced with zero held credit at shutdown. Charges are medians of each boot's mean service interval, from just before arming the actor timer through exception entry and frame save. They include user work. Gate delay, polling, selection, settlement and the return to the client fall outside that interval. These figures measure neither round-trip latency nor fairness.

Two additional tests interrupt a real EL0 loop on each engine.

| Case | A on CPU 0 | B on CPU 1 |
|---|---|---|
| [First request exhausts](../build/passive/exhaust.log) | Expired, 20 ms spent | Busy, zero spent, 40 ms refunded |
| [Second request exhausts](../build/passive/overrun.log) | Reply retained, 0.67 µs spent on HVF | Expired, 40 ms spent |

On HVF, B waited 20.031 ms in the first case. The blocked client spent zero ticks. **The waiting CPU still polls in EL1.** A scheduler could park that caller and run unrelated work. For now the harness deliberately keeps both CPUs at the rendezvous.

## What we checked

- [GNATprove](../build/passive/proof.log) discharged 109 checks across the project. The [contracts](passive.ads) cover local offers, preserving balances through binding, matching tokens, charging only a running call, full refunds on refusal and one wake per settlement. Each CPU is the sole writer of its own account.
- [TLC](model/Passive.tla) explored 36 distinct states for one pair with two- and three-tick grants. Under weak fairness it checks eventual settlement, exclusive service, attribution, conservation, waiting credit, quarantine and single wakeup. [Four injected faults](../build/passive/tlc.log) produced counterexamples for double activation, cross-charging, losing a refund and resuming a quarantined actor.
- The [TCG trace](../build/passive/trace.log) checks exception returns to one initial actor entry and 15 subsequent receives in eight pairs. The two expiration traces check the interrupting CPU and which replies ran.

The model assumes an atomic claim and handoff and combines timeout with refusal of the waiter. It abstracts expiry at the last tick. The guest distinguishes a timer IRQ from a reply trap and caps the debit at the grant. Simultaneous deadline and reply, cancellation during handoff and failed CPUs remain open. The checks do not prove assembly, memory ordering or a real-time bound.

## Scope and next experiment

This fixture knows both callers are present, with one pending call per CPU. A single generation-tagged word is enough to name the next owner. General arrivals need a way to register a waiter atomically with observing a busy actor. Otherwise a reply could see nobody waiting just before the other CPU goes to sleep. The next test should race registration, reply and cancellation while the waiting CPU runs unrelated work. Grant size should remain independent of admission order.

## Reproduce

From keel-spark with the [toolchain](../README.md#reproduce-on-apple-silicon) and cached TLC or JAVA and TLA_JAR set, run

```sh
./passive/prove.sh
./passive/model/check.sh
python3 passive/check.py tcg --runs 4
python3 passive/check.py hvf --runs 12
```

For images alone run `./passive/build.sh`. Inspect the generated [claim](../build/passive/trace.dis#L906), [handoff](../build/passive/trace.dis#L1005), [settlement](../build/passive/trace.dis#L1599) and [actor](../build/passive/trace.dis#L1775).
