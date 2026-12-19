# Keel · Revocable endpoint experiment

18 December 2026 · One vCPU, two EL0 actors, one endpoint

A local handle selects a protected slot owned by the caller. The slot records call, delegation and revocation rights, a revocation group and the epoch seen when issued. [Can_Call](authority.ads) checks the selector range, rights, nonzero epoch and one indexed comparison against the current epoch. [The generated code](../build/caps/shared/probe.dis#L427) has no ancestor loop. Replies continue to use the pending call ticket. The experiment lets already accepted calls finish.

## Authority through IPC

The [ordinary build](../ipc/authority.ads) accepts literal slot 1. The experiment substitutes a table in the same [dispatcher](../ipc/rendezvous.ads). Each actor gets eight slots by default. See the [capacity trials](SLOTS.md) for smaller builds. Eight 64-bit revocation counters and the two tables occupy 448 bytes. There is no allocator or new kernel assembly. See [boot grants and verification](BOOT.md) for the exact initial table, its limits and the proposed bootstrap actor.

The [demo](user.S) exercises a separate [test reply path](attachments.adb).

1. The client cannot invoke guessed slot 3 or empty slot 5. It calls via independent slot 1 and reserves slot 5 for a reply attachment.
2. The server presents its slot 3. A bad reply ticket leaves the receiver's slot empty. A valid retry installs a call-only grant in slot 5. The original stays with the server. The number 3 in the payload conveys no authority.
3. The client succeeds via slot 5. A second attachment targeting the occupied slot is rejected and the reply ticket remains usable. The server tries the raw group number 2 and its delegation slot 3. Both fail. The reply with revocation slot 6 succeeds. [Revoke](authority.adb) advances that group's epoch. The next call through 5 fails while slot 1 still works for the same endpoint.

SVC #2 and #3 are test extensions. Bad server selectors reject the reply while preserving the pending call. A client issuing either test extension halts the harness. The single CPU serializes validation, reply and installation. No user code runs between them. The experiment does not support arbitrary endpoints, simultaneous revocation on another CPU, cascading delegation, or reuse of receiver slots.

GNATprove discharged 56 checks across the capability experiment and its IPC dependencies. For a history with no future-issued handles, revocation preserves that invariant and leaves precisely the previously live handles outside the group live. Group epoch zero means permanently retired. A counter reaching its maximum retires on the next revoke. The proof includes the starting rights in the Ada initializer and assumes faithful image loading, frame capture and serialized execution. It does not verify the CPU, linker or a distributed protocol.

## Epoch scope is a policy decision

A common counter revokes the entire group, including copies of copies. Giving each child an independent counter by itself breaks parent revocation. One possible design for Cadet is a trusted userspace service that tracks derivations within a root grant. Only that service can create independently revocable branches. A local copy inherits its existing group and cannot escape it.

To revoke one branch, mark it denied in the service while serializing new issuance. Invalidate the root group's cached handles in Keel before acknowledging local revocation. Surviving branches revalidate lazily against the service under their own authenticated identities. They pay a cache miss. Never renew solely on presentation of a stale handle. Distinct root grants stay independent. This proposed tradeoff spends occasional extra work on survivors to keep local invocation bounded. A separate grant identifier and incarnation will be needed before reusing local slots. An old index alone must never designate a replacement object.

## Keep distributed policy outside Keel

| Userspace operation | Enforcement |
| --- | --- |
| Bind or unbind | Change a name in an actor's environment. Existing handles are unaffected. |
| Delegate | Request an attenuated attachment. Keel validates the local authority and installs the handle in a receiver-selected empty slot. |
| Revoke | Only the holder of revocation authority may invalidate a group. Namespace deletion alone cannot do this. |
| Online | A proxy asks the issuer to authorize each effect, failing closed during disconnection. |
| Leased | A trusted local service enforces expiry against trusted time. An unchecked direct handle must never outlive that service's control. |
| Snapshot | Transfer an immutable value. Further reads of live state and publishing results require separate grants. |
| Local | Withhold delegation rights and remote export. A holder can still relay answers unless confined. |

The node boundary requires authenticated remote grants and a userspace proxy. No raw kernel slot number is valid on the wire. Local epoch changes cannot instantly revoke offline authority on a disconnected machine.

## Measurements

Earlier measurements before adding a separate boot revoker. Median ns per complete IPC round trip on this Mac, eight paired comparisons per mode. Each sample subtracts a two-round boot from a million-round boot. Order alternates for both variants and boot lengths.

| Engine and map | Static | Epoch | Median paired change |
| --- | ---: | ---: | ---: |
| 9vz shared | 71.95 | 70.87 | −0.64 |
| HVF shared | 71.06 | 70.67 | −0.07 |
| 9vz split | 96.16 | 96.41 | −0.27 |
| HVF split | 95.70 | 95.45 | −0.17 |

The noise exceeds the small differences. This measures one hot grant lookup on call and the existing reply check. The benchmark omits the demo-only attachment handler. It does not time delegation, revocation, misses or network traffic. See [9vz samples](../build/caps/vz.log) and [HVF samples](../build/caps/hvf.log).

## Reproduce

Run from keel-spark with the [probe toolchain](../README.md#reproduce-on-apple-silicon) available.

```sh
./caps/prove.sh
python3 -B -m caps.bench tcg
python3 -B -m caps.bench hvf --pairs 8
python3 -B -m caps.bench vz --pairs 8
```

Use `./caps/build.sh` to build without proof. Without `--pairs` the runner checks the demo and both short IPC images. TCG also checks [the EL0 trace](../build/caps/split/demo.log) against the symbols of the linked image.
