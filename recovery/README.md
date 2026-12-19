# Keel · Who can spend the supervisor's time?

**Reserve recovery capacity before admitting work.** The supervisor owns a finite budget. Each client has a share of that budget and a place to hold one unfinished request. An exhausted share closes admission for that client. The [earlier mux experiment](../mux/README.md) tested the first, caller-funded cleanup. This separate probe tests what happens when that cleanup always fails.

## A shared budget fails

On one AArch64 CPU, A tries 64 requests, canceling every accepted one. It alternates two capability slots, claims B's identity in a message register and replays old tickets. B then tries five requests, including one cancellation followed by another ordinary request. In a separate trial A stops after taking a reservation. B also tries to cancel A's ticket. No client can directly call the supervisor or the job runner.

| EL0 scenario | A admitted | A recovery grants | B admitted | B recovery grants | Fund left |
| --- | ---: | ---: | ---: | ---: | ---: |
| Shared pool, negative control | 4/64 | 4 | 0/5 | 0 | 0 ms |
| Protected shares | 2/64 | 2 | 5/5 | 1 | 5 ms |
| A's recovery spins | 1/64 | 1 | 5/5 | 1 | 10 ms |
| A disappears with an open ticket | 1/1 | 0 | 5/5 | 1 | 15 ms |

[TCG](../build/recovery/tcg.log) and [HVF](../build/recovery/hvf.log) agreed. The build compares the EL1 .kernel sections byte for byte. All four were identical. The pooled run reproduces denial of service on purpose. The remaining fund counts undisbursed time, including time already committed to held requests or inaccessible to a quarantined client.

## Division of responsibility

**Keel at EL1** supplies [static eight-slot grants](transport.ads), separate address spaces, a caller identity preserved across the two synchronous hops and an aggregate maintenance balance of 20 ms at boot. [Dispatch](transport.adb) overwrites X2 with the original client badge. The mux can run a timed job on donated time. Only the supervisor can request a job on its own fund. A one-second request is refused in each guest. Keel checks available ticks, debits a grant before dispatch and uses the virtual timer to interrupt a spinning job. Admission, rejections, the policy calls and initial cleanup draw on the ordinary caller's budget.

**The supervisor at EL0** calls [SPARK policy code](policy.adb) on a 56-byte book in its private stack page. The [linker](map.ld) places policy_step in user text. The supervisor selects either one pool of four grants or two grants per client. Each grant covers a single job of up to 5 ms. A started job consumes the entire grant even if it finishes early. This intentionally limits both CPU allocation and the number of attempts. The table reports grant accounting, not measured CPU consumption. IRQ delivery can lag the requested time.

1. Admission holds one grant for a fresh ticket. Each badge has its own mux record and supervisor state. The two handles for A share both.
2. Normal completion returns the held grant. B can do more ordinary work than it has grants.
3. Cancellation runs a caller-funded 5 ms cleanup that writes a ticket into a simulated resource record and spins. The IRQ returns control to the mux. The supervisor validates the ticket, changes its state to Repairing and tries the same notification twice. Only the first can launch recovery.
4. A successful recovery clears the resource and frees the request record. A timed-out recovery leaves that badge quarantined. No automatic retry, refund or new admission follows. Other badges continue to work.

See the [EL0 actors](user.S), [generated supervisor](../build/recovery/split.dis#L1183), [generated SPARK policy](../build/recovery/split.dis#L1296) and [stuck recovery IRQ trace](../build/recovery/stuck.log).

## Limits and next design decision

This is a single funding period with two preassigned principals and a fixed test schedule. The supervisor and mux are trusted. The one-shot runner uses a shared worker address space for two simulated resources. Ordinary client execution is cooperative and charged at kernel entry. Only the jobs have enforced interrupts. This experiment shows isolation of maintenance credit. It gives no bound on how long B waits to run. A real scheduler must also limit CPU spent processing refusals, handle client death and preserve reservations across supervisor restart.

A deployment should attach the funding identity to the delegated authority. A child or a second handle should draw against the same sponsor unless someone explicitly transfers funded capacity. The prototype uses two aliases for one static caller. It has no dynamic delegation, remote identity or refill protocol. Minting a fresh allowance for every actor would reintroduce the problem. A future funding period must account for outstanding reservations and dirty records before issuing more capacity.

## Verification

GNATprove discharged 100 checks across the project and dependencies. [Policy contracts](policy.ads) cover refusal without mutation, ticket matching, the other client's balance in split mode and quarantine. Transport contracts cover grant debits, badge propagation and preservation of the other client's counters. The proof excludes the assembly, timer behavior and end-to-end scheduling.

[TLC](model/Reserve.tla) explored 100 distinct states with arbitrary interleaving of admissions, ordinary completions, recoveries and timeouts. It checks conservation, backing for admitted requests and per-principal bounds. The script requires counterexamples for a shared pool, independent allowances for alias slots and an unreserved retry. The model abstracts away ticket numbers, actual time and liveness.

From keel-spark with the [toolchain](../README.md#reproduce-on-apple-silicon) and the existing TLC cache or JAVA and TLA_JAR set, run

```sh
./recovery/prove.sh
./recovery/model/check.sh
python3 recovery/check.py tcg
python3 recovery/check.py hvf
```

Use ./recovery/build.sh for builds alone. The QEMU virt guest reuses the mux page tables, virtual timer and UART setup. The harness checks the serial ledger and, on TCG, interrupt PCs, job counts and persistent entry points.

The [budget follow-up](../budget/README.md) tests withdrawal of running credit and when a supervisor can safely reuse the remainder.
