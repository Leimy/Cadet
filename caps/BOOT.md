# Who grants the first capability?

The [standalone SPARK kernel example](../kernel/initial/README.md#recursive-creation) exercises recursive construction and attenuated rights with one finite CPU grant. The [live desktop](../kernel/initial/README.md#one-actor-on-multiple-cpus) also gives the initial actor authority to provision periodic services and share pages. The older experiment below concerns IPC capabilities and revocation.

## Running experiment

The trusted Keel image supplies the initial table in [Authority.Grants](authority.ads). Its data is present before the first ERET. The [entry code](../ipc/entry.S) sets up two actors. The client runs first. There is no login, init process, universal grant, dynamic actor creation or generic object lookup. The only endpoint is implicit.

| Holder | Local slot | Group | Boot rights |
| --- | ---: | ---: | --- |
| Client | 1 | 1 | Call |
| Server | 3 | 2 | Call and give a call-only copy |
| Server | 6 | 2 | Revoke group 2 once |

Only the client initiates calls in this harness. The server uses slot 3 to give and slot 6 to revoke. Both start at epoch 1. Revocation advances group 2, invalidating the grant, all its copies and its revoker. Client slot 1 stays usable. There is no reissue path yet.

Eight slots per actor and eight group counters are independent test bounds. The 24-byte handles plus the counters occupy 448 bytes for the two actors. The client starts with seven free slots. Revocation leaves stale slots occupied. A full table cannot accept a grant and there is no recycling. Before reuse, pair each selector with a slot generation so a delayed reference cannot name a replacement object. The group epoch and the call ticket serve different purposes.

## Proposed first real boot

Keep a small, trusted boot description in the image at first. A future authenticated loader could supply it. Keel checks object types, resource ranges, rights and target slots before releasing the first actor. Boot establishes the initial authority. Ordinary messages can only transfer or attenuate authority already held.

1. Make a short-lived EL0 bootstrap actor with explicit handles to bounded resource pools and the initial service images. It can be extremely powerful through those handles. Review it as trusted code.
2. Let it construct the memory manager, supervisor and device services, grant only the intended resources, then relinquish its remaining handles and exit. Dropping its handles must leave valid child grants intact. Explicit group revocation would instead invalidate the children. Keep recovery controls with a separately designated supervisor.
3. Treat the hostowner as a userspace administration role. An authentication service can delegate a maintenance session restricted to a named set of operations. No kernel identity check should let a hostowner bypass the capability table.

## How many slots?

Proposal for the first actor constructor. Let the deployer choose a fixed capacity per actor, with eight as the initial default. Charge the creator for the backing memory at construction. Keep the handle format independent of the default. Defer resizing until real workloads show the need.

A filter can transform arbitrarily many messages with the same input and output handles. A merger may hold one read-only input per sorted stream and still have a single job. A strict eight-slot ceiling could encourage replacing many narrow grants with a single powerful broker. Review the actual rights separately from table occupancy.

Illustrative [Sextant](../LANGUAGE.md#sextant) deployment for an eight-way merge

```scheme
(actor merge
  (requires (inputs (read-stream 8))
            (output write-stream))
  (budget (capability-slots 12)))
```

With one handle per stream, nine initial bindings leave three slots for incoming attachments. The deployer can reject an undersized budget before launch. At runtime a full table should reject an attachment without consuming the sender's grant or committing a partial reply. Ordinary messages using existing handles should still work. Namespace aliases can refer to an existing slot.

At the current 24 bytes per handle, eight entries occupy 192 bytes and twelve occupy 288 bytes, excluding other accounting. Measure peak occupancy, refused attachments and lookup time before setting a long-term default. Track stale slots separately until safe reuse exists. Eight remains the default. [Capacity trials](SLOTS.md) exercise the same grants at four and two slots per actor.

## Evidence

- GNATprove checks the Ada initial condition, attachment and revocation contracts. Boot image integrity, actual register restore and the MMU remain trusted boundaries.
- [Boot.tla](model/Boot.tla) explores a possible asynchronous extension. It starts from the fixed grants, permits up to three calls, and races cancellation and revocation with a single delayed attachment. TLC checked 2,388 distinct states for the original grant, table bounds and rejection of late installs. Deadlock checking is disabled because the model deliberately bounds calls. No liveness claim follows.
- Disabling epoch revalidation allowed a stale attachment to consume an empty slot. Disabling ticket revalidation delivered a canceled call's attachment to a later call reserving the same slot. These counterexamples concern the proposed asynchronous extension. The current single-CPU guest commits the reply and grant together.
- [Delegation.lean](model/Delegation.lean) proves that any finite chain preserving group and epoch and narrowing rights cannot gain revocation authority, and that changing the group's epoch invalidates all descendants. The model assumes these delegation rules. There is no mechanized refinement link to SPARK.

Run from keel-spark using the local build cache or supply JAVA and TLA_JAR and a Lean 4 executable. Checked with TLC 1.8.0, Temurin 21 and Lean 4.22.0.

```sh
./caps/prove.sh
./caps/model/check.sh
build/caps/tools/lean/bin/lean caps/model/Delegation.lean
python3 -B -m caps.bench tcg
python3 -B -m caps.bench hvf
python3 -B -m caps.bench vz
```

The [two-CPU activation probe](../duplex/ACTORS.md) exercises one step toward that bootstrap. An EL0 client consumes a one-shot grant to start a bound server from preallocated resources.
