# Keel · Two live clients and one persistent mux

**Cancel the request. Keep the mux alive.** A and B can each have an outstanding synchronous call on one CPU. The mux parks A, accepts B and keeps both payloads and reply tickets on its stack. A compiler worker starts on A's budget while B waits. This extends the [single-chain experiment](../nested/README.md) in a separate guest.

## What happens on cancel

1. A sets aside 5 ms from its own balance at admission. This is a test parameter. The [ledger](accounts.ads) refuses a zero, duplicate or unaffordable reservation. Normal completion refunds all of it.
2. A virtual timer interrupts the spinning EL0 compiler after 20 ms. The timer wakes an [EL0 callback](user.S) in A's domain. A tries B's ticket with a valid cancel capability, then its own ticket with a call-only capability. Both fail. The valid cancel syscall closes A's tickets 2 and 3. A receives cancellation and yields. Ordinary work through that yield, including the callback, uses A's ordinary balance.
3. The [SPARK dispatcher](session.adb) can run B immediately or schedule the mux cleanup first. The original mux resumes at its inner call with a canceled result. It checks its saved register and the two stack records. B's worker and the mux each test a stale A reply before returning the correct result on tickets 5 and 4. Only B's own service, including the test probes during that service, consumes B's balance.
4. The mux cleanup runs on its own stack in the mux address space. It clears A's record and gives back the unused reserve. If it spins, a second IRQ stops it. Keel marks A's record quarantined, spends the reserve once and leaves the dirty record out of circulation. The stopped compiler and cleaner never resume. In the deferred variant B has already finished by this point.

The [entry code](entry.S) saves seven frames. Split mode uses five address spaces, one per client, one for the mux and one per compiler worker. A's callback and the mux cleanup each use half of their respective domain's stack page. The cleanup shares the mux's authority over memory. Correct cleanup code must respect B's record. A malicious or corrupt cleaner could still damage it. A real mux needs request records that remain valid independently of stack reuse, with no shared locks held while a request is parked.

## What we measured

Median guest virtual-counter intervals in microseconds over 11 fresh boots per case on [QEMU HVF](../build/mux/hvf.log), split mappings. B latency starts at acceptance of A's outer reply or valid cancellation and ends at B's acknowledgement. It excludes the 20 ms that B already waited for the compiler interrupt. It includes A's yield, B's own service and the stale-ticket probes.

| Schedule | Cleanup elapsed | A charged for cleanup | Returned to A | B latency |
| --- | ---: | ---: | ---: | ---: |
| Normal reply | 0 | 0 | 5000 | 0.458 |
| Clean first | 0.167 | 0.167 | 4999.833 | 0.708 |
| Stuck cleanup first | 5000.125 | 5000 | 0 | 5000.625 |
| B first | 0.083 | 0.083 | 4999.917 | 0.542 |
| B first, stuck cleanup | 5000.083 | 5000 | 0 | 0.583 |

B spent zero ticks during A's work and cleanup in every run. The [harness](check.py) checks the original parked balance, the balance at resumption and a separate snapshot spanning cleanup, including when B has already returned. The guest emits its report after accounting ends.

**The cap bounds the bill.** Interrupt delivery, dispatch and host scheduling can add elapsed time. [TCG](../build/mux/tcg.log) took about 7.55 ms to stop the 5 ms spin. Excess time is unbilled in this probe. A scheduler would have to allow for that overhead. The tiny cleanup just clears two words, so the short timings are sensitive to counter granularity. These are illustrative measurements.

## Checks and scope

GNATprove discharged 95 checks including dependencies. [Contracts](session.ads) cover frame selection, preservation of B's saved frame and credit during A's service, mux register preservation except result registers, cancel authority and settlement. Assembly, actual memory writes, timing and scheduling progress are outside that proof.

The [TLA+ model](model/Cleanup.tla) starts with both requests live and uses a two-tick reserve. It explores cancellation racing with inner and outer replies, B progressing between cleanup steps and cleanup exhausting its reserve. TLC checked 20 distinct states, including eventual B completion and settlement under weak fairness in this finite scenario. Deliberately resetting the mux loses B on cancellation. Billing B violates independence on the first cleanup tick. The script requires both counterexamples.

This is a fixed two-request schedule with one cancelable client, static tickets, a cooperative client callback and acknowledgement, and one compiler stub per request. Only the two deliberate spins have timer enforcement. The schedule selector is test input. A production scheduler should own that choice. Quarantine consumes capacity until a supervisor reclaims it. There is no general scheduler, retry budget, safe record reuse or rollback of external effects yet.

## Reproduce

From keel-spark with the [toolchain](../README.md#reproduce-on-apple-silicon) and the existing TLC cache or JAVA and TLA_JAR set, run

```sh
./mux/prove.sh
./mux/model/check.sh
python3 mux/check.py tcg
python3 mux/check.py hvf --runs 11
```

Use ./mux/build.sh for builds alone. The probe assumes QEMU virt GICv3 and PL011 addresses. TCG checks the [exception trace](../build/mux/split/deferred-overrun.log) against [generated code](../build/mux/split/deferred-overrun.dis#L755), including a single entry at the mux start address and both interrupted PCs.

The [supervisor follow-up](../recovery/README.md) tests how to protect other clients when one client repeatedly forces cleanup failure.
