# First hosted Space

[Two local processes](loopback.c) exchange bounded messages over the host's TCP loopback interface. The child owns one Space. The parent replays saved four-CPU guest reports from [external recovery](../relief/README.md). The guest uses no NIC. These observations cannot trigger recovery or grant authority.

The [Lua service](space.lua) accepts one event schema, Recovered, with an ID, a sponsor and a positive number of charged counter ticks. One Space generation holds at most eight records. An exact retry returns the original cursor, and reusing an ID with different contents returns a conflict. Readers supply an independent cursor and a sponsor filter or wildcard. Reading leaves the event available to others.

The [test](check.lua) drops an acknowledgement after storing the first record. Every subsequent operation opens a new TCP connection. The test checks duplicate suppression, conflicting ID reuse, malformed records, independent reads, filtering and resuming from a cursor. A fixture reset clears all records and deduplication state, advances the generation and rejects both an old reader and a delayed old publication. This exposes the generation boundary. A real resynchronization protocol must also fetch a consistent snapshot.

The test uses an ephemeral port on 127.0.0.1 for its lifetime, one bounded request per connection and a single serial server. It has no authentication, persistence, cross-host replication, automatic retention or live connection to a guest. Both reader cursors live in the test client. Use it only as a local test.

## Reproduce

From keel-spark, run [the recovery build and TCG checks](../relief/README.md#reproduce) first. With a host C compiler and loopback socket permissions, run

```sh
./spaces/check.sh
```

## A path to distributed Cadet

1. **Stream live facts.** Feed the guest's existing serial reports to a hosted bridge as they arrive. Give each publication a stable source and event ID, a schema version and units. Let separate observer processes resume with independent cursors.
2. **Exercise failure.** Persist one authoritative log and deduplication index, restart the server after a lost reply, and pull a snapshot when a cursor predates retention. Keep installation authority local. A client can query the recorded result of a recovery attempt after losing a reply.
3. **Bring up a native link.** Give one userspace driver a narrowly scoped device mapping, DMA-safe buffers and interrupt notification. Test one virtio-net queue pair and a packet echo on QEMU. Then connect an EL0 network service providing IP, UDP and TCP to the same Space protocol. Bind access per actor through a network-service capability.
4. **Cross the trust boundary.** Authenticate peers and define how a local grant becomes a revocable remote reference. Start with one home authority for exclusive operations. During a partition, observers may retain local facts while exclusive recovery waits for the authority. Independent replicated authorities require explicit agreement and a way to reject stale owners.

A Linux or macOS socket can exercise the protocol today. A kernel conditional store cannot elect independent machines across a partition. The useful common interface is the operation, its identity and the result an actor can query after reconnecting.
