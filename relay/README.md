# Keel · Changing the sponsor during nested synchronous IPC

**The execution budget can change while the reply path stays fixed.** Client A calls a mux. The mux calls a compiler stub. With both callers blocked, a timer interrupts the compiler. Keel withdraws A's compiler grant. An independent actor B supplies a new grant and resumes the same compiler. Its reply returns to the mux and then to A.

## Who pays for blocking?

A blocked actor consumes zero CPU ticks waiting. The code executing on its behalf can still consume donated credit. Elapsed time, CPU time and the account paying for CPU time are three separate observations.

For this experiment A sets aside 10 ms of its 60 ms pool for the mux, covering forwarding and the return path. A separate 50 ms pool funds the compiler's initial grant. The client authorizes recall after one 5 ms slice. The [chain](../nested/chain.adb) holds the mux reserve. Only intervals executed by the mux debit that reserve. The [sponsorship code](../refuel/backing.adb) holds the separate compiler accounts. The reserve is an experimental choice that lets the mux return a result even when A's entire compiler grant has run out.

B commits a 1 s maximum grant for the compiler. The unused amount returns to B automatically upon reply or cancellation. The grant gives B no access to the original payload or return path through the funding API. A fifth test actor has its own time and a cancellation grant scoped to A's call. In the delay case that actor runs for 25 ms after B commits credit and before B dispatches the compiler.

## What ran

The [EL0 actors](user.S) use five distinct address spaces on one CPU. The compiler stub sums 50,331,648 integers into the payload. The work count is fixed, so time parked cannot complete the computation. The mux adds 17 on the way in and complements the result on the way out. A verifies the reply independently using the arithmetic series formula. Every successful guest returned 0xfffb7ffffe7f3510.

| Transition | Runnable actor after transition | Outstanding replies |
| --- | --- | --- |
| A calls mux | Mux | 2 to A |
| Mux calls compiler | Compiler on A | 3 to mux, 2 to A |
| IRQ, stop and recall | B | Both unchanged |
| B funds compiler | Test agent, then B | Both unchanged |
| B resumes compiler | Compiler on B | Both unchanged |
| Compiler replies with 3 | Mux on the original reserve | 2 to A |
| Mux replies with 2 | A | None |

The [TCG trace](../build/relay/fast.log#L16) shows the IRQ at the compiler's loop. The [return sequence](../build/relay/fast.log#L64) resumes at the saved instruction and subsequently reaches the two original continuations. The guest compares all 34 saved compiler words across sponsorship. The mux and client check their own private stack records.

B tries replying with the correct inner ticket. The dispatcher rejects the wrong actor. A stale funding ticket, an inner ticket presented for outer cancellation and a stale inner reply presented by the mux all fail. The cancel case exercises valid outer cancellation while B's grant is attached. Both pending calls close, B spends zero compiler ticks and A receives one cancellation. The compiler stays stopped.

## Measurements

Median intervals from [11 QEMU HVF boots per case](../build/relay/hvf.log). Compiler columns show time billed to the two grants. The mux column includes the deliberate stale reply attempt on successful returns. The final column counts waiting charges to A during the parked interval and to the mux over its entire inner call.

| Case | A blocked (ms) | Compiler on A (ms) | Compiler on B (ms) | Mux work (µs) | Waiting charges (ticks) |
| --- | ---: | ---: | ---: | ---: | ---: |
| Immediate handoff | 12.526 | 5.000 | 7.524 | 0.583 | 0 / 0 |
| Other actor runs 25 ms | 37.398 | 5.000 | 7.396 | 0.583 | 0 / 0 |
| Initial grant exhausted | 12.395 | 5.000 | 7.393 | 0.625 | 0 / 0 |
| Canceled after funding | 5.001 | 5.000 | 0 | 0.333 | 0 / 0 |

The [host checks](check.py) require exact tick conservation for each compiler account, an unchanged mux balance while blocked, and the expected result or cancellation. The delay case bills the 25 ms to the test agent. The guest also checks that B's grant has spent zero before resumption. These checks passed on [TCG](../build/relay/tcg.log) too.

A blocked actor retains its frame, stack, tickets and any reserved resources. Deadlines still advance. This fixture charges intervals between kernel entries, including dispatch work. Sponsor control code and the client's setup and final checks are outside the measured grants. Timer delivery may run late. The debit saturates at the available grant. This is a fixed single-call schedule with one change of sponsor. Only the compiler has enforced timer preemption. Exhausting B's grant or the mux reserve would halt this test. A production scheduler still needs a policy for those outcomes.

## Proof and reproduction

GNATprove discharged 114 checks including dependencies. The [dispatcher contracts](relay.ads) cover frame preservation during the change, sponsor independence of the IPC state, mux charging and authority for the inner reply. The shared [funding contract](../refuel/backing.ads) now explicitly preserves spent ticks across control operations. The proof excludes the hardware, assembly, and end-to-end execution trace.

The [TLA+ model](model/Relay.tla) starts after the first interruption and explores 21 distinct states. It includes cancellation before and after the inner reply, delay and the two return edges. With weak fairness in the bounded model, the client eventually gets one outcome. The checker requires counterexamples for redirecting the reply to B, billing A for waiting, and delivering a late result after cancellation.

From keel-spark with the [toolchain](../README.md#reproduce-on-apple-silicon) and the existing TLC cache or JAVA and TLA_JAR set, run

```sh
./relay/prove.sh
./relay/model/check.sh
python3 relay/check.py tcg
python3 relay/check.py hvf --runs 11
```

For a build alone use ./relay/build.sh. Read the [Ada dispatcher](relay.adb), [generated dispatcher](../build/relay/fast.dis#L844) and [generated userspace code](../build/relay/fast.dis#L1660).

The [next experiment](../delivery/README.md) exhausts A's mux reserve after the compiler replies. A different actor funds the remaining return work or cancels the parked call.
