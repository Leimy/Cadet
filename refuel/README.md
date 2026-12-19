# Keel · A new sponsor for a parked actor

A timer interrupts an EL0 child running on parent A's time. A recalls the grant. An independent actor B then attaches its own credit to the **same child**. The next ERET into the child uses the interrupted PC, registers, stack and address space. The child needs no funding protocol. Its only syscall in the finite test is the final result.

## Follow the handoff

1. A supplies 40 ms from its own 60 ms pool and requests a 5 ms slice. The child puts sentinels in its private stack and several registers, including X0 through X3, then counts iterations in X24.
2. A timer IRQ saves the frame. Keel charges A and returns to A's control code. A recalls its grant, receiving the unspent balance. The child is now parked. It has no CPU credit and keeps its execution state.
3. A third actor has credit and knows the current parking ticket but lacks the right to fund this child. Its attempt fails. B has a target-specific grant and an independent 80 ms pool. It tests a stale ticket and an overdraw, then attaches 40 ms. A rival with the same ticket loses the race.
4. A and B both issued their first grant at **epoch 1**. A attempts to recall B's grant, run the child on B's time and displace B. All fail. B dispatches the child. The [dispatcher](dispatch.adb) compares every saved word against a diagnostic copy and selects the child's existing frame. Only the original frame is restored.
5. The child finishes or a second IRQ interrupts it. B receives its own unused credit. A delayed funding offer for the previous parking event fails. A completed child cannot be funded again, even with the latest ticket.

The [TCG trace](../build/refuel/finish.log#L23) records the IRQ's ELR. The [later ERET](../build/refuel/finish.log#L169) returns to that address in the [loop](../build/refuel/finish.dis#L1549). The [host check](check.py) independently verifies both PCs and that the entry point ran exactly once. The finite loop checks its stack, register values and returns 0xcafe. The loop counter must advance across both slices.

## Authority and accounting

The [SPARK transitions](backing.adb) use two distinct identifiers.

- A **parking ticket** selects one opportunity to fund the child. It advances on release. The first valid offer wins. Knowing the number conveys no rights.
- A grant is identified by its **sponsor and epoch**. The sponsor comes from the running actor's protected identity. A matching epoch alone cannot run or recall someone else's grant.

Funding, dispatch and recall have separate slots. Funding alone changes no user registers and passes no sponsor capabilities into the child. A separate run operation selects the saved frame. Every sponsor has a separate [credit book](../budget/credit.ads). Time spent in the test controllers is outside the child grants.

Median virtual-counter charges and refunds in ms over [11 HVF boots per case](../build/refuel/hvf.log). Each row uses the same grant size for A and B.

| Child workload | Each grant | A charged | A refunded | B charged | B refunded |
| --- | ---: | ---: | ---: | ---: | ---: |
| Finish after resumption | 40 | 5.000125 | 34.999875 | 14.998042 | 25.001958 |
| Spin until each slice ends | 40 | 5.000125 | 34.999875 | 5.000125 | 34.999875 |
| Exhaust both grants | 5 | 5 | 0 | 5 | 0 |

The finite workload reads the counter until 20 ms after its start. Time continues while parked. The two charges exclude the intervening controller work and do not measure the handoff latency. The two spinning variants have no practical finish deadline. IRQ delivery can run late. The [TCG checks](../build/refuel/tcg.log) and HVF checks require exact conservation in integer ticks, with charges capped at the grant.

## Scope and verification

One CPU, one child, four controllers, five separate ASIDs. A fixed test schedule orders the controllers. The new sponsor is preauthorized at boot. The parent may still make a future offer if it holds a valid right and the child parks again. Withdrawing funding is therefore distinct from forbidding the child to execute. An administrative stop would need a separate authority and state.

The preserved frame comprises X0–X30, SP_EL0, ELR_EL1 and SPSR_EL1. FP and SIMD trap in this fixture. The test uses no blocking IPC, device operations, dynamic capability transfer, migration or concurrent CPUs. External effects and elapsed time are not rolled back.

GNATprove discharged 104 checks across this project and its dependencies. The [contracts](backing.ads) cover authorization, independent accounts, refusal without mutation and settlement. [Dispatch.Step](dispatch.ads) preserves all 34 words of the saved child frame. The assembly and MMU are outside the proof.

The [TLA+ model](model/Sponsor.tla) explores 41 states with two rival offers, one original sponsor and one abstract unit of progress per tick. Disabling owner verification, parking ticket validation or preservation of progress produces three separate counterexamples. The model checks safety and abstracts away hardware state and timing.

From keel-spark with the [toolchain](../README.md#reproduce-on-apple-silicon) and the TLC cache or JAVA and TLA_JAR set, run

```sh
./refuel/prove.sh
./refuel/model/check.sh
python3 refuel/check.py tcg
python3 refuel/check.py hvf --runs 11
```

Use ./refuel/build.sh for builds alone. See the [EL0 actors](user.S), [generated dispatcher](../build/refuel/finish.dis#L736), [generated funding logic](../build/refuel/finish.dis#L1114) and [shared frame assembly](../five.inc).

The [nested IPC follow-up](../relay/README.md) changes the compiler's sponsor with both client and mux blocked and checks delivery to the original caller.
