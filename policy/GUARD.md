# Who supervises the supervisor?

A domain has a finite chain of funded actors. [Sextant](sextant.fnl) is a small build-time Fennel library. The [deployment](deployment.fnl) names the two C entry points and supplies the grants in milliseconds.

```fennel
(local {: actor : supervise} (require :sextant))

(print (supervise (actor :scheduler 5)
                  (actor :successor 3)))
```

The build translates this into a [header](../build/policy/guard/deployment.h). The binding is static. The actor names are linked entry symbols. The library rejects invalid symbols, fractional or out-of-range grants and direct self-supervision. There is no runtime parser in Keel.

## Where the decisions live

The [primary supervisor](guard.c) runs in EL0 and uses the actual [Fennel policy](choose.fnl). The policy runs in a different address space and has its own time reserve. The primary retains dispatch authority. The fixture forces a stale choice by withdrawing the last urgent waiter while the supervisor is deciding. Keel rejects that choice. The failures below occur with the compiler suspended on its original client's grant.

The [port](guard.S) meters each activation from return preparation to trap entry. It arms the virtual timer with the remaining credit. The synchronous trap path settles the old grant before accepting a syscall. At zero credit the operation is dropped even if the timer IRQ has yet to arrive. The [SPARK accounting function](service.adb) charges at least one counter tick per entry and caps the debit at the available credit. Short polling calls cannot renew a grant. Calls into the VM and dispatched jobs have their own accounts. Time blocked waiting for them is excluded from supervisor spending. Most kernel work is outside this ledger. Interrupt delivery can be late, so 5 ms is an accounting limit rather than an elapsed-time guarantee.

On exhaustion Keel retires the old continuation and constructs a clean frame for the prebound successor. The successor has a private stack, a seventh address space and its own pre-funded credit. The old stack and VM memory are inaccessible there. The endpoint has a single active continuation. No job selection takes place in the handoff.

The [successor](guard.c) reads a fresh snapshot, checks the previous job's completion receipt and chooses work using a small C policy. The fixture exposes the competing job's settled time as the receipt. A positive value means it already ran. The successor needs no state from the old C stack. This experiment has a fixed set of jobs and a single dispatch endpoint on CPU 0. It does not recover arbitrary application state.

## What happened on four CPUs

| Probe | Deliberate fault | Observed outcome |
|---|---|---|
| healthy | None | Fennel made the choices. The standby grant stayed untouched. |
| spin | Primary loops in EL0 | Timer PPI 27 retired it. The successor ran the competing job and resumed the compiler. |
| poll | Primary repeatedly calls observe | Every entry spent credit. Both timer and syscall entry caught exhaustion. |
| cascade | Fennel loops, then the primary loops | The policy used its 2 ms grant and the primary spent its own 5 ms. The successor completed both jobs. |
| both | Primary and successor each loop | Both grants ran out. The domain stopped with the build's loan held and no fabricated reply. |
| late | Primary loops after the competing job finishes | The successor saw the receipt and dispatched only the unfinished compiler. |

On 18 December 2026 the [HVF run](../build/policy/guard/hvf.log) passed 32 boots per case. In poll, PPI 27 won 22 times and syscall entry won 10 times. The primary entered between 67,552 and 72,184 times. In cascade the median debit for the successor was about 0.71 µs across its own activations. This excludes the jobs it dispatched. See the [raw counters and charges](../build/policy/guard/hvf.csv). The [TCG run](../build/policy/guard/tcg.log) passed six boots per case.

The [Lua checker](guard.lua) checks the accounts, observed revisions, address-space identifiers, retry and completion counts and the original grant. Successful runs also check the exact compiler intervals, final checksum, one wake per client and both waiters' refunds. The stopped case checks that the loan remains reserved, that previous spending is recorded and that no reply was issued. The fixture prints the stopped state and exits QEMU. A real deployment would need an independent authority to restart the domain or settle that outstanding loan. There is no infinite sequence of automatically funded replacements.

## Verification and reproduction

[Guard.tla](model/Guard.tla) abstracts each grant into three ticks. A trap can arrive through an IRQ or a syscall. Service time elapses independently of the blocked caller. The model assumes eventual trap and service progress and ends at a valid dispatch or a stopped domain. [TLC](../build/verification/policy.log) explored 33 states and found the expected failures when a poll renews credit, a late dispatch is admitted, a blocked parent is charged or a held client loan is refunded. The model abstracts from the assembly, precise latency, memory ordering and the choices made in userspace.

[GNATprove](../build/policy/proof.log) discharged 69 checks across the service project and shared page code. The [contracts](service.ads) include strict progress of a positive grant and access permissions on the recovery image. The port remains a tested implementation. See the generated [debit](../build/policy/guard/spin.dis#L1220), [handoff](../build/policy/guard/spin.dis#L1252) and [EL0 successor](../build/policy/guard/spin.dis#L2433).

Use the [policy build prerequisites](README.md#reproduce) and the [verification tools](../VERIFICATION.md). From keel-spark run

```sh
./policy/build.sh
./policy/prove.sh
./policy/model/check.sh
build/lua/lua-5.4.8/src/lua policy/guard.lua tcg 6
build/lua/lua-5.4.8/src/lua policy/guard.lua hvf 32
```

The original six policy timing images remain separate controls. The guarded images skip the timing batches and meter the primary from its first entry. The tests cover hangs in userspace. Kernel stalls, malicious syscall arguments and recovery from arbitrary exceptions are outside this experiment.
