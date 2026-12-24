# The cost of working offline

[Run the two-desktop exercise](../display/README.md#work-offline-with-a-station-space) to try competing edits and deletions against a persistent Station.

**Cadet design principle.** An actor with a local copy should be able to continue useful work while disconnected. It should need no distributed lock for the duration of that work. A local commit makes a promise about the fork. Publishing to the parent requires a separate decision. If that decision fails, keep the work and explain why.

## A quote on the train

Before boarding, a clerk takes a fork of the shop's Space. The rate is 6. On the train the clerk quotes seven hours at 42. Meanwhile the shop changes its rate to 8.

Both writes succeeded. The shop has no record of approving 42. The clerk has no way of knowing that 8 is the latest price. Calling the local result a **draft** tells the truth about what either side can promise.

On reconnection the clerk can preview the merge. Cadet compares the inputs that produced 42 with the fork point, current fork and current parent. The parent changed the rate, so Cadet refuses to publish the stale total. The clerk can retain the old draft, prepare a new one at 56 or ask someone to authorize a price exception. A retry by itself has learned nothing new.

The price of availability comes due at merge. It may be a quick version check, a recomputation, a conversation, or an edit that never gets accepted. There is also a cost during the trip. The clerk must tolerate stale information and cannot promise a final shared outcome. Reserving the last seat requires coordination or a previously allocated right to sell that seat.

## Where CAP applies

During a network partition, a replicated read/write service cannot guarantee both a single linearizable view and availability for every request at every functioning replica. See [Gilbert and Lynch on CAP](https://groups.csail.mit.edu/tds/papers/Gilbert/Brewer2.pdf).

Cadet gives the fork its own identity. A local write can complete while the parent is unreachable because it changes a different object. Reading the fork can return an older price. Publication to the authoritative parent must wait until it is reachable. Each Space still serializes its own commits. Multiple selected records may receive different merge decisions.

The current REPL models independent work in one process. The [replica experiment](COMPACTION.md) exercises disconnection and snapshot catch-up over loopback. Neither demonstrates automatic synchronization between laptops.

## Is a Space a CRDT?

Consider two clerks who both start at 6. One proposes 8 and the other proposes 9. With today's conditional merge, accepting 8 first causes the other proposal to conflict. Accepting 9 first reverses the outcome. The rejected fork remains available. **Order affects the parent.** This is optimistic concurrency control with an explicit acceptance step.

A conflict-free replicated data type specifies how replicas that have received the same updates converge. Some data types avoid conflicting choices entirely. A counter can include both increments. A multi-value register can preserve concurrent prices as the same set `{8, 9}` everywhere. The replicas agree on the alternatives even if the shop still needs a person to choose the price. See [Preguiça, Baquero and Shapiro on concurrent register writes](https://arxiv.org/pdf/1805.06358#page=5).

That distinction suggests a design rule. Choose a merge law for each kind of data when one fits. Keep explicit approval where publishing an answer is a business decision. Detecting a conflict and retaining both forks is useful on its own. It does not establish convergence.

## What Cadet checks today

- A fork carries a fixed origin through compaction. Parent and fork keep separate journals.
- A proposed output carries the versions read by its job. Deletion and recreation change identity even when the new value looks identical.
- A [live guest reply](../formula/LIVE.md) passes a check against the fork at collection time. Later, a selected merge passes a separate check against the parent.
- A fork may deliberately vary an input for a what-if calculation. Selecting just the result does not automatically publish the assumption. Review the proposed inputs and outputs together when the two must agree.
- The checks cover recorded reads. They cannot discover a price copied from a phone call or enforce arbitrary business invariants.
