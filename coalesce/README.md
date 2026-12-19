# Two concurrent cancellations, one scheduling decision

Keel publishes the current dependencies and their version together. The C scheduler chooses a job in EL0 and presents that version when dispatching. Keel commits the choice only if the same version still holds. A rejected choice returns `RETRY` before starting a timer, binding a payer or advancing the execution epoch.

CPU 0 runs a [C17 scheduler](scheduler.c), a [C++20 compiler stand-in](compiler.cc) and an unrelated C job. CPU 1 funds the build. CPUs 2 and 3 have urgent calls blocked behind it and each runs a [C cancellation continuation](actors.c). All nine images share identical code and data except for a single EL0 instruction that selects the test scenario.

The four original scenarios below test publication and dispatch. Five [additional scenarios](HELPING.md) test a helper that can finish sending when the publishing CPU stalls.

## The race at the decision point

| Scenario | What the guest forces | Observed result |
|---|---|---|
| [merge](../build/coalesce/merge.log) | Both writers read version 6 before either can install its withdrawal. The first sender holds the interrupt until both publications finish. | One writer retries its atomic update. Two withdrawals advance the version twice. One SGI reaches CPU 0. |
| [during](../build/coalesce/during.log) | After the first interrupt the scheduler chooses the build using version 8. CPU 3 withdraws before the scheduler commits. | Version 9 wins. Keel returns RETRY, the scheduler observes again and runs the medium job first. |
| [after](../build/coalesce/after.log) | CPU 3 waits until CPU 0 has resumed the build in a new epoch. | The first interrupt has already been handled. CPU 3 must send a second one. |
| [open](../build/coalesce/open.log) | The callbacks share a release time, with no barrier ordering the two updates. | Both publication orders occurred. One or two interrupts can be correct. |

In the original experiment on 18 December 2026 the [HVF run](../build/coalesce/hvf.log) passed 32 boots per scenario and the [TCG run](../build/coalesce/tcg.log) passed six per scenario, plus four traced boots. In the 38 open runs, 37 merged and one required a second interrupt. This distribution depends on the host. The merge fixture forces contention. CPU 2 published first in 19 boots and CPU 3 in the other 19.

Every boot checked two full 250 ms refunds with zero spending, one wake per client, the compiler's final sum of 16,777,216 terms plus its input, and the original caller's exact service intervals across interruptions. The checksum workload is synthetic. Interrupts are virtual GICv3 SGIs. The [Lua harness](check.lua) checks both the number of software sends and the drains. Independent TCG traces count actual IRQs, scheduler returns and C/C++ entry points.

## Where the policy lives

The [SPARK transition](domain.adb) computes a proposed new word. The [AArch64 port](entry.S#L62) compares and conditionally installs the complete proposal. If another CPU changed the state, the port recomputes the proposal. The snapshot version supplied by userspace stays fixed throughout that loop. A stale scheduler choice must return to userspace for a fresh decision. The kernel cannot repair that choice by silently replacing the caller's version.

The word is local to one scheduling domain. The extra fields in the report and the fixture barriers are instrumentation.

| Bits | Meaning |
|---|---|
| 0–2 | Outstanding callers including a bound caller |
| 3–4 | Compiler's current payer, zero at receive |
| 5 | A job is executing |
| 6–7 | Reserved |
| 8–23 | Execution epoch, advanced at successful dispatch |
| 24–39 | Epoch to reconsider, zero when no notification is owed |
| 40–63 | Version of this domain state, advanced by every successful update |

A withdrawal removes its own bit and publishes the epoch to reconsider atomically. In the original four scenarios only the writer changing the notification field from empty to pending [sends the SGI](entry.S#L203). In the [helping scenarios](HELPING.md) another CPU can send while the notice is pending. The [receiver](entry.S#L361) drains the field and stops the matching execution in one update. A stale notice leaves the running job undisturbed. Once the current execution stops, changes during policy evaluation invalidate its snapshot. If dispatch wins first, the next withdrawal can signal the new epoch.

The scheduler gets a compact ready set and payer plus a version. Priorities remain private to the [C decision function](scheduler.c#L5). The domain word, notification field and counters are internal to Keel.

## What the checks establish

- [GNATprove](../build/coalesce/proof.log) discharged 136 checks across the project. The [contracts](domain.ads) cover version increments, dispatch freshness, payer preservation on cancellation and notification handling. The proof applies to the pure transition on well-typed inputs.
- [TLC](model/Coalesce.tla) explored 65 distinct states for two writers, interrupt publication and delivery, and an independently running scheduler. [Four broken variants](../build/coalesce/tlc.log) resurrected a canceled caller, admitted a stale choice after an early check, sent duplicate interrupts or lost a required wakeup.
- [Lean](model/Burst.lean) handles an arbitrary finite list of serialized withdrawals during one execution with no intervening drain. A nonempty list makes the old version stale. No withdrawn caller can remain in the final set. An initially empty notification field gives exactly one send obligation for the burst.
- [Helping](model/Helping.tla) explored 44 distinct states with four additional [counterexamples](HELPING.md#why-allow-both-cpus-to-send). This model assumes a helper eventually runs and interrupts are delivered. The publisher may stop forever.
- The original scenarios assume atomic publication, coherent memory and eventual progress of the writer responsible for sending. The assembly, compiled EL0 code, GIC ordering and correspondence between models and guest are outside those proofs. A writer stalled after publication and before sending can delay the whole domain. The guest has no fixed bound on retries.

This experiment trades counter width for a single atomic commit. The 16-bit epoch and 24-bit version are deliberately small and refuse wraparound. The fixture must be retired at exhaustion. A production design needs a wider or safely renewable identity and handling of a failed sender. The domain has three one-shot callers, one pinned compiler and a trusted scheduler. Offer arrival during execution, canceling an accepted call, migration and new dependencies spanning multiple domains remain separate problems.

## Reproduce

From keel-spark with the [cross toolchain](../README.md#reproduce-on-apple-silicon), Clang and Clang++ targeting AArch64 ELF, cached TLC/JRE and Lean, run

```sh
./coalesce/prove.sh
./coalesce/model/check.sh
build/caps/tools/lean/bin/lean coalesce/model/Burst.lean
./coalesce/lua.sh
build/lua/lua-5.4.8/src/lua coalesce/check.lua tcg 6
build/lua/lua-5.4.8/src/lua coalesce/check.lua hvf 32
```

The [bootstrap script](lua.sh) verifies the Lua 5.4.8 archive against the digest from [Lua’s download archive](https://www.lua.org/ftp/) and builds it under build/lua. An existing Lua 5.4 interpreter also works. The checker uses timeout and QEMU. Run ./coalesce/build.sh to rebuild the guests independently of the proof.

The [assembly listing](../build/coalesce/merge.dis) includes the [conditional store](../build/coalesce/merge.dis#L276), [SPARK transition](../build/coalesce/merge.dis#L1606), [C scheduler](../build/coalesce/merge.dis#L1771) and [C++ actor](../build/coalesce/merge.dis#L1928). See [userspace languages](USERSPACE.md) for the calling convention.
