# Keel capability slots · first capacity trial

Keep eight slots per actor by default. For each new workload, record peak occupied slots per role, stale slots still taking space, failed receives and round-trip latency. Retain the same rights in smaller builds. A smaller table that forces a wider grant fails that test.

## 18 December 2026 · One client and one passive server

The [functional guest](user.S) starts with one client grant and two server grants. Exactly one attachment commits. The client uses the new handle and the server revokes its group. Neither actor releases storage. The counts follow from the boot grants and the checked sequence of operations. There are no occupancy counters in the timed path.

| Role | Occupied at boot | Peak occupied | Live after revocation | Stale after revocation |
| --- | ---: | ---: | ---: | ---: |
| Client | 1 | 2 | 1 | 1 |
| Server | 2 | 2 | 0 | 2 |

The client keeps an independent call handle. Both server grants become stale, including the one-shot revoker. Reply tickets live outside the slot table. An ordinary call can still complete with a full table. A second attachment to the occupied destination is rejected before the server completes its reply. With two slots there is no other free destination. This guest cannot fit in one slot per actor without changing its grant structure.

The [build](build.sh) assigns local selector numbers so the same roles fit. Group IDs and eight epoch counters remain constant. The table size includes both actors and the counters, as reported by the linked authority__grants symbol.

| Slots per actor | Client call / receive | Server give / revoke | Bytes per actor | Total bytes |
| ---: | --- | --- | ---: | ---: |
| 8 | 1 / 5 | 3 / 6 | 192 | 448 |
| 4 | 1 / 2 | 3 / 4 | 96 | 256 |
| 2 | 1 / 2 | 2 / 1 | 48 | 160 |

GNATprove discharged 56 checks for each capacity. All three functional guests passed on TCG, HVF and 9vz with shared and split mappings. The separate TLA+ model retains the original eight-slot layout.

## Timing

Median nanoseconds per complete IPC round trip. The [runner](slots.py) rotates capacity order and alternates boot order across six pairs of two and one million calls. The timed guest uses one hot client grant. It excludes the transfer and refusal tests. The original eight-slot benchmark images stayed byte-for-byte identical.

| Engine and mapping | 8 slots | 4 slots | 2 slots |
| --- | ---: | ---: | ---: |
| 9vz shared | 70.18 | 70.62 | 73.19 |
| HVF shared | 71.40 | 71.03 | 70.40 |
| 9vz split | 95.15 | 95.93 | 95.96 |
| HVF split | 95.88 | 95.55 | 95.92 |

Shrinking saves storage. The timings show no consistent speed advantage across engines. This single workload cannot establish how often two slots will suffice for future actors. Keep a separate entry for each new actor role as the system grows.

## Reproduce

From keel-spark with the [probe tools](../README.md#reproduce-on-apple-silicon) installed, run

```sh
for n in 8 4 2; do ./caps/prove.sh "$n" || exit 1; done
python3 -B -m caps.slots tcg
python3 -B -m caps.slots hvf --pairs 6
python3 -B -m caps.slots vz --pairs 6
```

Use `./caps/build.sh` instead of `./caps/prove.sh` for builds alone. Omitting the capacity selects eight. Four and two use separate directories under build/caps.

## Three-context nested IPC

The [nested probe](../nested/README.md) has fixed rights and no attachments. The client uses two slots (call and cancel), the mux one (forward), the compiler zero. Replies use separate tickets. This gives another small example. It leaves open how many handles a mux managing concurrent clients would need.

## Two live clients

In the [persistent mux probe](../mux/README.md), each client has two grants (call and cancel own), the mux has one compiler grant and the workers have zero. The mux holds two separate request records and reply tickets. Neither consumes an endpoint slot. The callback uses its client's table and cleanup is a one-shot continuation. This measures two clients sharing one downstream service, leaving fan-out to distinct endpoints open.

## Supervisor recovery

The [recovery probe](../recovery/README.md) gives clients two aliases for the mux, the mux two grants (supervisor and caller-funded job), the supervisor one grant for its own timed jobs, and the worker zero. The two aliases share one admission allowance.

## Revocable CPU budgets

The [budget guest](../budget/README.md) gives the parent seven of eight selectors. Five exercise split, run, recall, independent sibling dispatch and preauthorized recall. Two are fixture operations for frequency lookup and reporting. The child has one forwarding selector, the grandchild zero, and the sibling and replacement have one yield selector each. Budget attachments use separate protected epoch fields in this probe.

## Funding a parked child

In the [sponsorship probe](../refuel/README.md), the parent, new sponsor and rival each have three operations for the child (fund, run and recall) plus three fixture selectors. The outsider has only two fixture selectors. The child receives no new slots when it resumes under a different sponsor.

## Nested IPC with a new sponsor

The [relay probe](../relay/README.md) exercises one call selector each for client and mux, two for the new sponsor (fund and run) and one scoped cancellation selector for the agent. Reply tickets stay separate from slots. The compiler receives no new capabilities on resumption.

The [return-path probe](../delivery/README.md) gives the agent two independent selectors. Slot 2 cancels A's outstanding call. Slot 3 funds the parked mux at its current generation. The grant supplies no reply authority and the mux needs no additional slot.

## Interprocess tail call

The [tail-call probe](../tail/README.md) gives each client a mux selector in slot 1 and the mux a compiler selector in slot 1. A's callback holds only its scoped cancellation right in slot 2. Moving the reply right changes the holder in the live call record. The compiler needs no persistent slot to reply.

The [pipeline probe](../pipeline/README.md) uses one selector per forwarding actor for the next destination. The client's callback retains a separate scoped cancel selector. The current holder uses the call's existing credit and reply right without allocating a persistent slot for either.

The [fork/join probe](../forkjoin/README.md) uses a client fork selector and one scoped cancellation selector in its callback. A worker's identity and group generation scope its one completion right and spending limit. A successful join publishes the result vector once.

The [EL0 quorum controller](../quorum/README.md) holds four worker selectors and a separate revoke selector, using five slots. Each completed worker consumes its return right. The remote test reserves worker 4's share until the owner receives a trusted stop acknowledgement.

## Two callers, one passive actor

The [two-CPU guest](../passive/README.md) gives each client two selectors. Both use slot 1 to call the actor. A can offer its own grant through slot 2 and B through slot 3. These are fixed test bindings. Both clients try the ungranted selector first. The actor needs no persistent slot for the current reply or donation. A pending call grants no authority to sponsor an interrupted handler.

The [four-CPU priority experiment](../inversion/README.md) uses two selectors per client, slot 1 for the compiler and slot 2, 3 or 4 for that client's own scheduling context. In the scheduler's namespace slot 1 grants dispatch within one domain. That grant can change the next slice length and cannot replace a running call's payer.

In the [withdrawal experiment](../inversion/WITHDRAWAL.md), CPU 3's sibling continuation has selector 5 for canceling its own queued call. Neither funding selector 4 nor a stale ticket can withdraw it. The right ends at acceptance. It gives no authority to stop the build or choose the next runnable job.

The [coalescing experiment](../coalesce/README.md) gives each of the sibling continuations on CPUs 2 and 3 selector 5 in its own namespace. Each can withdraw only its own queued call. Neither the version observed by the scheduler nor the execution epoch confers authority. Dispatch still requires the scheduler role and selector 1.
