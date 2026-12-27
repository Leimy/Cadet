# Keel execution grants and one-shot replies

This is a language-independent specification of the mechanisms exercised by the [quorum guest](README.md). It covers one owner CPU and at most one outstanding remote reservation per group. It omits the test harness, register layout and scheduling policy.

## State

A group has a generation, an open bit and four nonnegative tick balances.

| Balance | Meaning |
|---|---|
| Available | Returned credit the owner may spend |
| Local | Unspent credit assigned to local workers |
| Held | Credit reserved for the remote CPU while its final charge is unknown |
| Spent | Settled execution charges |

Each local worker has a slice limit and a one-shot right to return a word. Both belong to the same generation. The owner identifies workers from execution contexts it controls. Knowing a worker number or generation confers no authority. The controller holds selectors for dispatch and a separate selector for revocation.

At admission, partition the donation into disjoint slices. Local is the sum of those limits. Held, available and spent start at zero. A slice is a limit on the local account. Counting it again would create money.

## Transitions

The owner serializes all account changes. A rejected operation leaves accounting and rights unchanged.

1. **Dispatch.** Require an authorized target, an open group, matching generations and a live, nonempty slice. Bound execution by the slice and any smaller requested interval.
2. **Stop.** Once the local worker is stopped, transfer the smaller of elapsed time and slice remaining from local to spent. Reduce its limit by the same amount. On preemption preserve the right to resume with remaining credit. On a return consume the one-shot right, transfer the slice remainder from local to available and deliver the authenticated source, generation and opaque word to the controller.
3. **Reserve remotely.** Require a runnable slice and no existing remote reservation. Move the full slice from local to held. Disable local dispatch of that slice before granting the remote CPU permission to run. Bind the reservation to that CPU and generation.
4. **Revoke.** Require the revoke right and the open generation. Stop and charge any local runner first. Close the group, advance the generation and transfer all local credit to available in one serialized operation. All old dispatch and return rights are now invalid. Leave held untouched. If credit is held, request a stop on the bound CPU. The controller can observe this pending amount.
5. **Settle remotely.** The remote CPU stops the worker, captures its final interval and publishes an acknowledgement. It must never resume the old grant after acknowledgement. Only the owner can settle, once, using that trusted acknowledgement for the old generation. Charge the smaller of elapsed and held, return the remainder to available and clear held. Reject stale, duplicate or early acknowledgements.

Generation zero retires the group on counter wrap. Do not reuse a group or its acknowledgement storage while remote credit is outstanding. A missing acknowledgement keeps that credit unavailable. A timeout alone cannot certify that another CPU stopped.

## Invariants

- Available + local + held + spent equals the original donation throughout this experiment.
- Each live local slice draws from local once. No slice is both locally runnable and remotely reserved.
- A successful return consumes that worker's right. The last return has the same semantics as the first.
- Closure bars further result delivery. The only remaining charge can come from the already reserved remote interval.
- A worker can continue executing between logical revocation and physical stop. Cancellation cannot reverse effects that have already occurred.

The controller chooses whom to run, what a word means, how to distinguish agreement from conflicting replies, and when to revoke. Register conventions, page tables, interrupt transport and clock sampling belong to the port. A new implementation can reuse the [bounded model](model/Settlement.tla) and the accounting and outcome checks in the [host harness](check.fnl). The instruction trace checks are specific to this AArch64 build.
