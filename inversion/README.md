# Four CPUs and priority inheritance in userspace

A compiler is halfway through a background build. An editor asks for autocomplete. An unrelated medium-priority job becomes runnable on the compiler's CPU. Can the editor avoid waiting for that job without paying for the build?

**Yes, at the next scheduling decision.** While the compiler owns the build, the [EL0 scheduler](user.S#L56) gives the compiler the highest priority of its outstanding callers. Keel keeps the build's scheduling context attached across preemption. After the build replies, the scheduler selects autocomplete, then the medium job, then the remaining low-priority call.

This eliminates the extra delay caused by the medium job. The editor still waits for the remainder of the build. A compiler that needs faster responses could process a bounded amount of work per request, save a continuation at a consistent point and return to receive, or expose a separate actor over a snapshot. Blindly switching requests inside a mutation is unsafe.

The [remote cancellation experiment](WITHDRAWAL.md) interrupts the boosted handler and tests whether another urgent caller still needs it. The [epoch experiment](EPOCHS.md) holds the interrupt until the compiler is serving another client.

## Placement and timing

| vCPU | EL0 work |
|---|---|
| 0 | Scheduler, passive compiler and competing medium job |
| 1 | Background build client |
| 2 | Editor in the main test, ordinary caller in the placement test |
| 3 | Ordinary caller in the main test, editor in the placement test |

The compiler and competitor share a CPU deliberately. Freeing another CPU cannot by itself release a busy serial endpoint. Each caller publishes one request into a private slot with a release store. The scheduler's CPU acquires each offer independently. There is no global kernel lock or assumed order between the two late arrivals. While blocked, each client CPU executes a [separate EL0 continuation](user.S#L175) that verifies arithmetic batches and yields to check for a reply. The blocked frame and its grant remain untouched until needed.

The compiler sums 8,388,608 terms for the build. After the first 4,096 it yields, signaling the two later callers. The scheduler resumes the same handler with a 1 ms slice. A real virtual timer interrupt saves its registers. The fixture waits for both offers, attempts an illegal payer substitution and then applies the selected policy. The medium job is an 8 ms timer-based load. Each small request sums 1,024 terms. Each caller verifies the computed result in its original frame.

## What Keel enforces

- A client uses selector 1 to invoke the endpoint and its own funding selector (CPU ID plus one). Each tries an invalid selector first. Each successful call reserves 250 ms once. Size is independent of urgency.
- The [machine port](entry.S#L172) exposes the set of published calls and the identity currently holding the compiler. A fixed scheduler role with selector 1 may dispatch within this domain. Clients cannot install priorities. The [EL0 scan](user.S#L69) assigns ranks and recomputes the inheritance decision.
- [Select_Slice](dispatch.adb#L30) accepts a fresh owner at receive or resumes the existing owner. It limits the requested quantum to the remaining grant. A yield or timer stop preserves the owner and cumulative charge. A valid reply releases the owner and refunds unused ticks once. Expiration parks the owner in the SPARK transition and fails this fixture.
- Each call has its own [account](../duplex/receipt.ads). The scheduler cannot authorize the compiler to spend a queued client's balance on the build. The medium job has its own one-shot timer. The scheduler and spare test loops run on unmetered fixture time.

## Measurements · 18 December 2026

The [checker](check.py) compares the images byte for byte outside three settings in the EL0 page. These are the inheritance flag, urgent mask and cancellation flag. Each digit below is a dispatch. Digits 1, 2 and 3 identify the client funding the compiler. Digit 4 is the medium job. The first two dispatches cover the prefix and timed portion of the build.

| EL0 policy | Order | HVF response | HVF request charge | TCG response |
|---|---|---:|---:|---:|
| Editor on CPU 2, no inheritance | 114123 | 9.980 ms | 0.417 µs | 17.424 ms |
| Editor on CPU 2, inheritance | 111243 | 1.975 ms | 0.375 µs | 9.260 ms |
| Editor on CPU 3, inheritance | 111342 | 1.975 ms | 0.375 µs | 9.330 ms |
| No editor, inheritance enabled | 114123 | 9.979 ms | 0.375 µs | 17.797 ms |

Medians over [24 HVF boots](../build/inversion/hvf-epoch.log) and [six TCG boots](../build/inversion/tcg-epoch.log) per policy, alternating run order. Response runs from the requesting client's call trap through the compiler's reply trap. It excludes remote rescheduling. The last row measures the ordinary CPU 2 request. Charges include the timer setup and exception path through frame save. The harness reconstructs every debit from the six dispatch timestamps, voluntary yield, IRQ and three replies. It checks full conservation, zero outstanding credit, one wake per client, continued work on each remote CPU, and rejection of the payer swap. Both later clients posted by the IRQ in all 120 baseline boots.

## Verification and limits

[GNATprove](../build/inversion/proof.log) discharged 117 checks across the project, including the [dispatch contracts](dispatch.ads). The separate [TCG trace](../build/inversion/trace.log) checks all four CPUs, a single timer interrupt, resumption inside the build loop and two subsequent receives. Generated code includes the [EL0 policy](../build/inversion/inherit.dis#L1550), [selection](../build/inversion/inherit.dis#L1358) and [stop accounting](../build/inversion/inherit.dis#L1398).

The [TLA+ model](model/Inversion.tla) explored 67 states with either arrival order, three choices of editor and optional withdrawal of waiting calls before a decision. It checks attribution, binding, removal of stale boosts, priority inheritance and progress under weak fairness. [Fault injection](../build/inversion/tlc.log) caught missing inheritance, stealing a waiter's budget, a persistent boost and rebinding during a handler. The model collapses dispatch to one service unit and assumes atomic decisions. The [withdrawal model](model/Withdrawal.tla) separately explores asynchronous interruption.

This is one scheduling domain with a pinned compiler, three one-shot callers, static grants and a trusted scheduler. The competitor shares the scheduler's address space. Client siblings share their respective runtime domains. There is no interrupt on arrival, general run queue, cancellation of an accepted request, ticket reuse, transitive boost, deadline guarantee or proof of assembly or hardware memory ordering. The barrier after the interrupt is experimental scaffolding. A general scheduler needs to handle offers arriving just after a snapshot and bound the delay until the next decision.

## Reproduce

From keel-spark with the [cross tools](../README.md#reproduce-on-apple-silicon) and cached TLC or JAVA and TLA_JAR set, run

```sh
./inversion/prove.sh
./inversion/model/check.sh
python3 inversion/check.py tcg --runs 6
python3 inversion/check.py hvf --runs 24
```

For just the eight images run `./inversion/build.sh`.
