# Quorum in userspace and a first two-CPU stop

The [EL0 controller](user.S#L34) counts matching votes from distinct workers. It chooses when to stop asking and when to revoke the group. Each worker returns one word. The [SPARK operations](leases.adb) handle credit and one-shot return authority. They store no votes, threshold, completion counter or result array.

The [portable specification](SPEC.md) describes the state transitions independently of the implementation. The older [fork/join guest](../forkjoin/README.md) is retained as a baseline. This experiment replaces its kernel join with an individual return to userspace.

## Policy experiments

The [checker](check.py) compares every byte of the seven boot images outside their single 4 KiB EL0 page. Those bytes match. Only the user page varies between experiments.

| Image | Votes consumed in order | Controller decision |
|---|---|---|
| first | 37 | 37 |
| pair | 37, 37 | 37 |
| three | 37, 37, 37 | 37, revoke the remaining worker |
| four | 37, 37, 37, 37 | 37 |
| dissent | 37, 42, 37, 37 | Wait for worker 4, then accept 37 |
| split | 37, 37, 42, 42 | No agreement |
| smp | 37, 37, 37 | 37, interrupt worker 4 on CPU 1 |

The controller verifies the source and generation, tracks distinct sources and counts the two possible votes. It probes an already consumed worker selector, an unauthorized revoke and a stale generation. All three fail. The controller occupies slots 1 through 4 for workers and slot 5 for revocation. It runs on separate, unmetered test time. These are local voting stubs without a network or a consensus protocol.

## Local cancellation

Each worker has 50 ms of a 200 ms donation. On one CPU, worker 4 runs first until preempted after 48,000 guest ticks. It remains eligible while the first three workers run. A fourth vote resumes that frame when required. Every reply settles just its own slice. The controller can instead revoke the group in constant work with respect to the number of local workers.

The [first](../build/quorum/first.path), [second](../build/quorum/pair.path) and [third](../build/quorum/three.path) thresholds all produced the same sequence of 214 instructions from the valid revoke syscall's exception vector through ERET. [Credit.Revoke](../build/quorum/three.path#L111) runs once. No worker scan is needed. The preceding preemption, vote processing, and eventual storage reuse are separate costs.

## Remote cancellation

The [AArch64 port](entry.S) boots CPU 1 through PSCI. It enters EL0 in worker 4's address space with a separate virtual timer as a backstop. The [remote stub](user.S#L123) spins without polling. CPU 0 receives three local votes while CPU 1 is active. The [TCG trace](../build/quorum/smp.log#L13) shows the CPU 1 handshake and the [interrupt on CPU 1](../build/quorum/smp.log#L90). The interrupt handler checks SGI 1, the worker's interrupted PC and a nonzero loop counter before reporting success.

Only CPU 0 writes the budget book. It moves the remote slice out of the local account before starting CPU 1. At revoke it closes the generation, refunds local balances and sends an interprocessor interrupt. CPU 1 stops the worker and publishes a stop timestamp using release ordering. CPU 0 acquires that acknowledgement before [settling](leases.adb) the held credit. The remote worker cannot resume in this fixture.

The prototype sends one interrupt to one known remote CPU. Dispatch and controller time are scripted. The test harness waits for readiness and later polls for the acknowledgement after the controller has observed the pending reservation. If the timer fires first or the stop cannot be verified, the probe fails and the host times out. A scheduler for general use needs failure handling, concurrent return and migration races, and a way to retire reservations without polling in the kernel.

## Measurements

All 217 boots in the [HVF run](../build/quorum/hvf.log) passed, plus the seven [TCG cases](../build/quorum/tcg.log). Medians below use 31 boots per policy. Independent medians may differ slightly from a sum. The harness checks exact tick conservation on every boot.

| Three matching votes | One vCPU | Two vCPUs |
|---|---:|---:|
| Returned by the three responders | 149.956 ms | 149.955 ms |
| Returned by local revoke | 48.000 ms | 0 ms |
| Held pending remote stop | 0 ms | 50.000 ms |
| Returned after remote settlement | 0 ms | 49.950 ms |
| Total returned | 197.955 ms | 199.905 ms |

The local worker runs a deliberately longer initial slice. These timings cannot establish a multicore speedup. The local median from revoke dispatcher entry to the controller's next syscall was two 24 MHz ticks, about 83 ns. On two vCPUs, from the same starting point, the controller reached its next syscall at 3.125 µs, CPU 1 sampled its stop at 3.917 µs and CPU 0 completed settlement at 4.000 µs. These are guest counter measurements under virtualization. Remote interrupt delivery and stop latency have no constant-time guarantee.

## Verification and reproduction

[GNATprove](../build/quorum/proof.log) discharged 143 checks across the project. The [contracts](leases.ads) cover conservation, local slice consumption and the one-shot remote settlement guard. The assembly, interrupt delivery, trusted mailbox and memory ordering are outside these proofs. The [TLA+ model](model/Settlement.tla) explored 96 states under weak fairness. It allows additional reserved execution after revocation. [Fault checks](../build/quorum/tlc.log) find early refund, stale acknowledgement, duplicate settlement and late return.

From keel-spark with the [toolchain](../README.md#reproduce-on-apple-silicon) and cached TLC or JAVA and TLA_JAR set, run

```sh
./quorum/prove.sh
./quorum/model/check.sh
python3 quorum/check.py tcg
python3 quorum/check.py steps
python3 quorum/check.py hvf --runs 31
```

Use `./quorum/build.sh` for the images alone. Read the generated [controller](../build/quorum/smp.dis#L1775), [dispatcher](../build/quorum/smp.dis#L1418), [remote interrupt handler](../build/quorum/smp.dis#L857) and [settlement operation](../build/quorum/smp.dis#L1350).

The [next experiment](../duplex/README.md) makes CPU 1 a persistent replying server and races its reply against CPU 0's cancellation without a global lock.
