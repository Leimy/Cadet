# Recovering a domain from another CPU

After [both local supervisors](../policy/GUARD.md) exhaust their grants, the compiler is suspended with the original build loan held. CPU 0 publishes failure epoch 2. Two EL0 maintenance actors on CPUs 2 and 3 can offer independent, prepaid grants and replacement templates. The canceled callers have already verified their refunds. Each maintenance actor reuses its own domain's retired caller frame and stack with a fresh entry point. The new supervisor runs on CPU 0 with a private stack and an eighth address space.

## One installation and one payer

The [sponsors](actors.c) present local selectors and the observed failure epoch. The port checks the saved frame, pinned CPU, ASID and completed caller role. The [SPARK proposal](claims.ads) checks two eight-slot namespaces. The caller cannot supply an arbitrary PC, target domain or credit amount.

| Sponsor | Supervision slot | Funding slot | Prepaid credit | Authorized entry |
|---|---:|---:|---:|---|
| CPU 2, domain 2 | 5 | 7 | 2 ms | replacement_a |
| CPU 3, domain 3 | 6 | 8 | 4 ms | replacement_b |

The [installation word](entry.S) contains the failure epoch, an installed grant, two balances, current supervision rights and a winner identifier. The winner also selects the authorized template. A single [conditional store](../build/relief/race.dis#L1357) advances the epoch, consumes the winner's one-shot credit and publishes the funded template. The loser sees a changed word and has no debit to undo. A failed exclusive store retries only while the entire expected word matches.

CPU 0 acquires the installed word and creates the fresh frame. The test deliberately holds the winner inside its syscall after the store until the replacement finishes. Even so, CPU 0 can run the replacement without waiting for another message. The final join with the sponsors is for reporting. The new actor reads revision 9 and selects the unfinished jobs in userspace. Keel meters the new grant separately, then records both final sponsor balances and the amount consumed. Unused credit goes to the winning sponsor's settlement record. This fixture has no second spending cycle.

## Results

All 128 [HVF boots](../build/relief/hvf.log) and 24 [TCG boots](../build/relief/tcg.log) passed. Each race starts with both eligible actors observing the same installation word. The test gates force both possible orderings in separate runs.

| Case | 32 HVF boots | 6 TCG boots |
|---|---|---|
| Unordered race | A won 29, B won 3 | A won 1, B won 5 |
| A first | A won 32 | A won 6 |
| B first | B won 32 | B won 6 |
| Revoke A before publishing the failure | B won 32 | B won 6 |

The split depends on timing. It offers no fairness guarantee. The [Lua checker](check.lua) verifies the old supervisors both timed out, exactly one replacement activated, the address space and entry matched, both canceled clients were refunded, and the suspended compiler completed its original request with exact accounting. It also checks wrong selectors, a stale epoch and replay after success. See the [per-boot ledgers](../build/relief/hvf.csv).

[GNATprove](../build/relief/proof.log) discharged 93 checks including shared page and service code. [Relief.tla](model/Relief.tla) explored 72 states with no progress assumption on the winning sponsor after commit. It assumes the home CPU eventually runs and settles the replacement. [Four counterexamples](../build/verification/relief.log) show two winners with a blind store, lost funds when charging the loser, stale authority when ignoring revocation and stalled recovery when the winner must acknowledge. The model also permits revocation after observation. The guest only injects revocation before publishing the failure. The model and SPARK checks do not verify the assembly or hardware memory ordering.

This is a pinned, single-failure experiment with two preallocated offers. CPU 0 polls while stopped. The maintenance actors have fixture execution time separate from the grants they offer. No general actor loader, repeated failure handling, cross-machine election or network capability protocol is implied. Each recovery path still depends on CPU 0 being alive. The compact word works because all four CPUs share coherent memory.

## Reproduce

From keel-spark with the [policy toolchain](../policy/README.md#reproduce) and [model tools](../VERIFICATION.md) available, run

```sh
./relief/build.sh
./relief/prove.sh
./relief/model/check.sh
build/lua/lua-5.4.8/src/lua relief/check.lua tcg 6
build/lua/lua-5.4.8/src/lua relief/check.lua hvf 32
./spaces/check.sh
./spaces/check.sh tcg
./spaces/check.sh hvf
```

The first Space check replays the saved reports. The last two run [live Space observers](../spaces/README.md) with the separate `live-a` and `live-b` images. These add serial events and a final acknowledgement before the report. The four original trials retain their UART format and run without the bridge.
