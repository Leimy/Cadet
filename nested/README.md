# Keel · Nested synchronous IPC and cancellation

18 December 2026 · AArch64 · one CPU · one outstanding chain

The [EL0 test](user.S) has a client, a passive mux forwarding one request at a time, and a passive compiler stub that complements a word. Each has its own register frame and stack. Split mode uses three translation roots and distinct ASIDs. Shared mode maps all three stacks into one userspace. The client alone supplies scheduling credit.

## The rule

The first **outer** completion wins. A compiler reply satisfies the inner call. The mux still owes the client a reply, so cancellation can win until Keel accepts the mux's outer reply. Keel serializes events at entry on this CPU. A pending timer interrupt does not retroactively undo an accepted reply.

| Event | Running after the handoff | Pending tickets on the first call |
| --- | --- | --- |
| Client calls mux | Mux | 2 |
| Mux calls compiler | Compiler | 2 and 3 |
| Compiler replies | Mux | 2 |
| Mux replies | Client | None |
| Valid root cancellation in any active phase | Client | None |

[Chain.Step](chain.adb) subtracts elapsed virtual-counter ticks at every transition, saturating at zero. One balance follows the chain. There is no balance to copy back or refund. The next root gets 4 and its child gets 5. Ticket exhaustion refuses further calls. Exhausting the budget parks this guest. It has no replenishment or general preemption policy.

The [proof scenarios](races.adb) use 500 example ticks. After the client spends 5, the mux spends 15 and the compiler spends 125, cancellation returns control with 355 left. The same code checks replay, duplicate cancellation, and both orderings of completion versus cancellation. These are illustrative tick counts.

## Interrupting a worker that never calls Keel

The first call in each IRQ fixture arms a 20 ms virtual timer. The compiler spins in a two-instruction loop with no syscall or poll. The [exception code](entry.S) requires the saved PC to fall inside that loop. Both variants use the QEMU virt [GICv3 fixture](gic.inc), virtual timer PPI 27 and one CPU. See Arm's [generic timer](https://developer.arm.com/-/media/Arm%20Developer%20Community/PDF/Learn%20the%20Architecture/Generic%20Timer.pdf) and [GIC overview](https://developer.arm.com/-/media/Arm%20Developer%20Community/PDF/Learn%20the%20Architecture/GICv3_v4_overview.pdf).

- **Timeout** — the client authorizes cancellation in advance. The IRQ returns directly to the original client with X0 = 1 and X1 = 0.
- **Explicit cancellation** — the same IRQ simulates an external event. The original client remains blocked. Keel suspends the compiler and runs an EL0 callback in the client's domain, using a fourth frame and the lower half of the client's stack page. The callback tries the wrong capability and then a mismatched ticket. Both fail. A valid cancel syscall returns to the original client with X0 = 2 and X1 = 0. Handler time consumes the same balance.

[Handoff](handoff.adb) clears both workers' saved general registers and restores their original PCs, stack pointers and status. Two subsequent calls succeed. During recovery the test deliberately submits tickets 3 and 2 again. Both are rejected. See the [checked IRQ trace](../build/nested/split/manual.log) and [generated code](../build/nested/split/manual.dis#L640).

Only disposable workers are safe to restart this way. Stack memory and external effects survive. A real compiler must stage outputs and publish only with valid authority. A stateful mux serving unrelated clients needs per-request cancellation and cleanup. The callback is test code that always cancels. It has no decline path or independent execution limit.

## Slot use and scope

[Chain](chain.ads) uses eight static rights slots per actor. The client uses two for call and cancel, the mux uses one for forwarding, and the compiler uses zero. Reply tickets are separate. This fixture specializes the routing and rights for two edges. It does not implement the [dynamic attachment experiment](../caps/README.md), arbitrary-depth stacks, multiple clients or multicore cancellation.

## Checks and timings

GNATprove discharged 125 checks across this project and its dependencies, including the transition contracts, dispatch and proof scenarios. Assembly, interrupt delivery, linker placement and actual memory isolation are outside this proof.

[TLC](model/Donation.tla) explored 190 states for two calls with delayed replies and cancellations. It checks that closed calls have exactly one completion, stale messages cannot advance another call and spent plus remaining credit stays fixed. Removing ticket validation or refunding a spent tick produced the expected counterexamples. This bounded safety model abstracts away interrupts, real tick durations and progress.

| Median ns for a full client → mux → compiler → mux → client trip | Shared | Split |
| --- | ---: | ---: |
| [QEMU HVF](../build/nested/hvf.log) | 139.76 | 190.40 |
| [Apple Virtualization via 9vz](../build/nested/vz.log) | 139.57 | 190.94 |

Six alternating pairs of two and one million calls per mode. Each sample subtracts the short boot and divides by 999,998. Each round includes four SVCs, four ERETs, bookkeeping and EL0 test work. These measure successful IPC with the timer disabled. IRQ tests ran on QEMU TCG and HVF only. The QEMU interrupt-controller addresses are specific to that machine.

## Reproduce

From keel-spark with the [probe tools](../README.md#reproduce-on-apple-silicon) and the existing TLC cache or JAVA and TLA_JAR set, run

```sh
./nested/prove.sh
./nested/model/check.sh
python3 -B -m nested.bench tcg
python3 -B -m nested.bench hvf --pairs 6
python3 -B -m nested.bench vz --pairs 6
```

Use `./nested/build.sh` for builds alone. TCG checks each EL0 return address and the interrupt PC against the linked image. The model script also checks that both deliberate faults violate the intended invariants.

The [two-client follow-up](../mux/README.md) preserves the mux continuation, bounds cleanup with a caller-funded reserve and measures when the second client finishes under two scheduling orders.

The [funding experiment](../relay/README.md) changes the compiler's payer mid-call while preserving the nested return path.
