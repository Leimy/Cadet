# Keel · Revoking a running budget

**A successful revoke means the old branch has stopped spending and its unused ticks are available to the parent exactly once.** An actor can remain parked with its registers intact. Revocation withdraws a source of CPU time. It does not undo writes, release locks or revoke unrelated access rights.

## The experiment

One CPU, five EL0 domains. The parent controls 100 ms of delegable credit. An independent sibling already has 20 ms. The parent splits 40 ms from the remaining 80 ms and runs a child for a requested 5 ms slice. In the nested test the child delegates 25 ms to a grandchild. The active borrower spins without polling or making system calls.

The single CPU gives us two ways to make the decision.

* **Explicit recall.** The virtual timer interrupts the runner. EL1 saves its frame, charges elapsed time and wakes the parent. The parent exercises its recall capability. In the resume control it first runs the same child for another slice. The TCG trace checks that the child resumed at the exact interrupted PC.
* **Armed recall.** The parent authorizes recall on slice expiry when dispatching. The child forwards part of the grant. The IRQ interrupts the grandchild and Keel closes the entire branch before the next ERET to the parent. See the [trace](../build/budget/armed.log) and [EL0 test code](user.S).

[Schedule.Dispatch](schedule.adb) checks the saved actor's attachment against the live epoch and caps the timer by the balance and remaining slice. Invalid calls and subdelegation cannot restart the slice. [Credit.Revoke](credit.adb) advances the common epoch, combines both unspent balances and credits the parent. The sibling has separate funding. Selecting a slot uses the calling actor's protected table. Supplying the current epoch cannot restore an invalid attachment.

The guest tries overdrafts, an unauthorized recall, an empty slot, a wrong epoch, duplicate recall, resuming either old borrower and using stale handles after reissue. A fresh 10 ms grant goes to a different actor. The sibling and replacement each run and return a distinct marker. The host checks exact conservation before and after both run.

## Results

Median guest virtual-counter intervals in ms over [11 QEMU HVF boots](../build/budget/hvf.log) per case. The charge includes exception and dispatch work between counter samples. These are budget accounting measurements. They do not measure the latency of a revoke syscall.

| Case | Original grant | Charged | Child left | Grandchild left | Refunded |
| --- | ---: | ---: | ---: | ---: | ---: |
| Direct | 40 | 5.000125 | 34.999875 | 0 | 34.999875 |
| Nested | 40 | 5.000125 | 14.999625 | 20.000250 | 34.999875 |
| Resume once | 40 | 10.000292 | 29.999708 | 0 | 29.999708 |
| Child exhausted | 5 | 5 | 0 | 0 | 0 |
| Grandchild exhausted | 40 | 5.000375 | 34.999625 | 0 | 34.999625 |
| Armed nested recall | 40 | 5.000125 | 14.999625 | 20.000250 | 34.999875 |

All six cases also passed on [TCG](../build/budget/tcg.log). The sibling held exactly 20 ms immediately before and after every recall. The grandchild exhaustion test gives the branch a 10 ms slice and the leaf only 5 ms, so the leaf hits its own limit first. Delayed IRQs can exceed a grant in elapsed time. The charge saturates at the borrower's remaining credit. Excess delay is unbilled here. The parent runs on a separate, unmetered control path in this fixture.

## What belongs in Keel

Userspace chooses the split, the slice, whether to resume and when to revoke. Keel protects the attachments, charges elapsed ticks, stops the runner, invalidates the branch and transfers the balance. The [supervisor policy](../recovery/README.md) can still decide whether abandoned work merits a separate recovery grant. A recall alone never creates that grant.

This prototype has a fixed branch of depth two and two successive recipients. The common epoch makes eligibility a single comparison per attachment. Direct and nested balances are explicitly stored. The code makes no claim about the cost of settling an arbitrary tree. The guest uses a fixed schedule and validates the two expected spin PCs on IRQ. The parent and recipient roles are trusted test programs.

## A second CPU changes the acknowledgement

The [TLA+ model](model/Recall.tla) explores one remote runner with a local balance. A request closes admission before the target has necessarily stopped. The target can spend more ticks until it receives the stop, then returns its final balance. Only after that acknowledgement can the owner issue a refund and complete revocation. A replacement grant has a fresh epoch. A failed or unreachable target would leave funds outstanding until it can be fenced or accounted for safely.

TLC explored 64 distinct states and checked conservation, exact settlement, exclusion of old runners and eventual completion under weak fairness for stopping and committing. Deliberately refunding early, ignoring the epoch and refunding twice each produced a counterexample. This is a bounded design model. Multicore interrupts, memory ordering, migration and crash recovery have no implementation here.

## Proof and reproduction

GNATprove discharged 110 checks including dependencies. The [ledger contracts](credit.ads) cover all valid books, saturating spend, conservation, failed operations and exact return. [Reuse](reuse.adb) composes those operations with arbitrary elapsed time and any nonzero epoch, including permanent retirement at rollover. The [dispatcher contracts](schedule.ads) cover dispatch eligibility, conservation and recall authority. The proof excludes assembly, timer delivery, hardware isolation and the fidelity of the TLA+ abstraction.

From keel-spark with the [probe tools](../README.md#reproduce-on-apple-silicon) and the existing TLC cache or JAVA and TLA_JAR set, run

```sh
./budget/prove.sh
./budget/model/check.sh
python3 budget/check.py tcg
python3 budget/check.py hvf --runs 11
```

Use ./budget/build.sh for builds alone. Read the [generated dispatcher](../build/budget/armed.dis#L713), [charge](../build/budget/armed.dis#L1312) and [revoke](../build/budget/armed.dis#L1345). The [entry shim](entry.S) uses the same [five-frame assembly](../five.inc) as the recovery probe. Both use QEMU virt with GICv3 and a PL011 console.

The [sponsorship follow-up](../refuel/README.md) tests whether a different sponsor can resume the original parked frame after recall or exhaustion.
