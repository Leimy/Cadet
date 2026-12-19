# When the sender stalls

CPU 2 withdraws its request and publishes a pending execution epoch in one conditional store. Then it stops. CPU 3 sees the pending epoch and sends a software-generated interrupt (SGI) to CPU 0. CPU 3 needs no authority over CPU 2's call or budget to do this. In this prototype the helper runs inside Keel on a poll or withdrawal. An application cannot name a target CPU or issue the SGI.

The [last check](help.inc#L56) saves an unnecessary write if the notice is already gone. Once CPU 2 has passed that check, it can pause for an arbitrarily long time before the [send instruction](help.inc#L93). CPU 3 can help in that interval. Both writes can reach the interrupt controller.

CPU 0 acknowledges the interrupt and [tries to drain the current notice](entry.S#L361). The successful atomic update clears the pending epoch and stops the matching execution. An [empty interrupt](help.inc#L105) restores the interrupted frame directly. If a new notice is already pending, even an old SGI can prompt a valid drain of the new notice. The interrupt carries no authority to stop a particular job. Scheduling policy remains in [userspace](scheduler.c).

## Four virtual CPUs

The [test gates](help.inc) deliberately pause a CPU at specific instructions. The tables count register writes by CPU 2 and CPU 3 separately, IRQ entries on CPU 0 and successful drains of the shared field.

| Test | Forced timing | Writes by CPU 2 + CPU 3 | IRQ entries | Drains |
|---|---|---:|---:|---:|
| help | CPU 2 rechecks after CPU 3 withdraws and CPU 0 drains | 0 + 1 | 1 | 1 |
| race | Both pass their final check before either writes | 1 + 1 | 1 or 2 | 1 |
| wake | CPU 2 resumes just as CPU 3 starts its check | 1 + 1 observed | 1 or 2 | 1 |
| late | CPU 2 passes its check in epoch 2 and sends in epoch 4 | 1 + 1 | 2 | 1 |
| solo | CPU 3 helps first, then withdraws its own call in epoch 3 | 0 + 2 | 2 | 2 |

On 18 December 2026 the [HVF run](../build/coalesce/help-hvf.log) passed 32 boots per scenario. In both race and wake, 31 boots delivered one IRQ and one boot delivered two. The [TCG run](../build/coalesce/help-tcg.log) passed six boots and one independently traced boot per scenario. These counts describe this run. They give no timing bound or probability for a physical GIC.

In late, the [Lua checks](check.lua) compare the programmed deadline with the timer register at the redundant interrupt. The same deadline remained enabled while the original build was running again. Every test checks the build's answer, exact charged intervals, one wake per caller and full refunds for both waiting clients. See the [reproduction steps](README.md#reproduce).

## Why allow both CPUs to send?

The [Helping model](model/Helping.tla) starts just after publication. It separates checking, writing and delivery, allows the GIC to merge writes, and permits a second publication after resumption. TLC explored 44 distinct states. Only the helper and delivery have weak fairness assumptions. CPU 2 can stop forever. The progress property requires every pending notice to eventually clear.

Four deliberately failing checks make the tradeoff visible.

- [Exclusive](../build/coalesce/model/Exclusive.log) lets CPU 2 keep CPU 3 out after checking. CPU 2 can then stop forever with the notice pending and no interrupt in flight.
- [RequireSingle](../build/coalesce/model/RequireSingle.log) asks for at most one physical write per publication. Two senders can both pass the check.
- [DoubleDrain](../build/coalesce/model/DoubleDrain.log) consumes a second interrupt as if it were another notification.
- [StopOnEmpty](../build/coalesce/model/StopOnEmpty.log) disables the timer of a later execution when the duplicate arrives.

[Coalesce](model/Coalesce.tla) checks publication and versioned dispatch under the original single-sender rule. [Burst](model/Burst.lean) counts logical obligations created by a burst. Helping examines how to discharge those obligations. The models have separate scopes. The [SPARK contract](domain.ads#L26) covers the pending test and transition. None of these verifies the assembly, memory ordering or GIC implementation.

## What a stalled CPU still owns

The guest holds CPU 2 in EL1 and eventually releases it. It must return to finish its own refund and wake its caller. CPU 3 restores notification progress only. The fixture explicitly leads CPU 3 to the pending domain. A deployed system needs a way for a helper to find the work, such as inspecting a bounded set of domains on existing kernel entries. If nobody checks, or delivery stops, the pending field alone cannot wake CPU 0. Unbounded retries or a crowd of helpers could also waste CPU time. This experiment permits one helper.
