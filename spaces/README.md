# Restarting a hosted Space during publication

Start with [Why work in a Space?](SPACES.md) for a hands-on introduction to choosing a Space, forking, merging and paying for automatic updates. The [Fennel walkthrough and command reference](REPL.md) also includes a preloaded `./spaces/repl.sh --demo`. Both run locally on the Mac. The TCP experiments below use separate journals.

For concurrent publication, snapshot transfer and offline edits, see [Catching up after compaction](COMPACTION.md). The original crash experiment below uses a single generation.

**Event 3 survives the death of the process that stored it.** The publisher loses the acknowledgement, retries the same request and receives `seen 3`. The two readers resume from different positions. Each holds its own Space generation and last delivered cursor.

```text
four-CPU QEMU guest ── UART ── host bridge ── TCP ── Lua Space ── space.log
                                                        ▲  ▲
                                    observer A ─────────┘  │
                                    observer B ────────────┘
```

The [live test](live.lua) runs two four-CPU boots against one Space. Each guest handles one failure. The first forces sponsor 2 to win and the second forces sponsor 3. Each poll starts an [observer process](observe.lua) with a checkpoint file. The test controls when to poll by event number, so the result is independent of wall-clock pauses.

| Cursor | Guest fact | A | B |
|---:|---|---|---|
| 1 | Both local supervisors exhausted their budgets | Reads 1 | Reads 1 and exits |
| 2 | Sponsor 2 installed a replacement | Reads 2 | Offline |
| 3 | Recovery charged to sponsor 2, Space worker killed after sync | Reads 3 after restart | Offline |
| 4 | Second boot reports a stopped domain | Reads 4 | Offline |
| 5 | Sponsor 3 installed a replacement | Reads 5 | Restarts and reads 2, 3, 4, 5 |
| 6 | Replacement finished, sponsor 3 charged | Reads 6 | Reads 6 |

The harness also drops one read response at cursor 1. This has no effect on either checkpoint. A second poll from B at cursor 5 returns no events. Both readers then see event 6. Six TCG runs and six HVF runs passed, covering 24 guest boots, 12 confirmed kills and 72 distinct publications. All 12 logs also passed a separate cold reopen after the test processes exited.

## Commit and restart

1. The [Lua service](space.lua) validates the request, checks the generation, looks up the publication ID and checks capacity. Publications, generation resets and compaction boundaries are journaled.
2. The [journal](journal.c) writes the sequence, byte count, original request and newline through a single locked append descriptor. The worker waits for `fsync` before updating its in-memory tables or replying.
3. In the live test, the worker stops immediately after syncing record 3. The [supervisor](loopback.c) sends `SIGKILL`, verifies the exit signal and starts a fresh worker. Only the supervisor's TCP listener survives on the server side. The pending request sees no reply.
4. Before accepting any connection, the new worker checks the Space header and replays complete records through the same Lua state transitions. This reconstructs generation, cursor order and the ID index together. No replay writes or separate index files are needed. A final unfinished line is removed. A malformed complete record stops startup.
5. The publisher reconnects once, using the identical request. The retry returns the original cursor without another append. The test compares the six journal entries with the six published events, including their IDs and payloads.

The header identifies the Space by its run directory name. The fixture keeps checkpoints with that directory. Each journal file has its own sequence numbers. Event cursors continue across compaction. The separate fixture reset clears the active index and restarts cursors at zero.

## Reproduce

From keel-spark with [the recovery toolchain](../relief/README.md#reproduce), a host C compiler and permission to bind loopback sockets, run

```sh
./relief/build.sh
./spaces/check.sh tcg
./spaces/check.sh hvf
./spaces/check.sh recovery
```

Each live invocation prints its temporary port and a directory under `build/spaces/`. Files `A` and `B` contain the readers' checkpoints. Both finish at `1 6`. Run `./spaces/check.sh reopen build/spaces/run.XXXXXX` with the printed directory to [verify the six records](reopen.lua) after a cold start. The `recovery` test checks incomplete and malformed appends on disposable copies.

The [saved-report check](check.lua) runs with `./spaces/check.sh replay` after `build/lua/lua-5.4.8/src/lua relief/check.lua tcg 6` saves the older reports. This test kills the worker after the first generation 2 publication. It verifies retry, stale cursors, reused offsets and capacity after reconstruction.

## How an event reaches a reader

Only the `live-a` and `live-b` images enable [serial events](../relief/entry.S). CPU 0 emits counter frequency, failure epoch, winning sponsor and charged ticks at the corresponding transitions. [The host](guest.c) reads the lines while QEMU is running. The [bridge](bridge.lua) publishes three records. Each ID combines a source, run, boot and sequence number. The first version has these wire formats.

```text
v1 <id> Stopped <failure-epoch>
v1 <id> Installed <sponsor>
v1 <id> Recovered <sponsor> <charged-ticks> <ticks-per-second>
```

After recovery and accounting, the guest waits for the bridge's acknowledgement before emitting the original 184-word report. This fixture makes the ordering observable. The [shared report checker](../relief/report.lua) verifies the recovery, and the bridge compares each live field with the report. The guest runs with four CPUs and no NIC. The host handles TCP on an ephemeral port at 127.0.0.1. The [EL0 networking guest](../net/README.md) remains separate.

The [server](loopback.c) handles one request per connection. For example, `next 1 1 * *` requests the first record after cursor 1 in generation 1. The last two fields select an event kind and sponsor. Either can be a wildcard. The [Space](space.lua) supports exact publication retries and reports a conflict if an ID is reused with different contents.

## How long can B stay away?

- **While the generation and history survive**, there is no time limit in the protocol. The observer flushes each output record before replacing its checkpoint by rename. A crash between delivery and checkpointing can repeat that record. Consumers with external side effects should use the event ID to recognize retries.
- **At eight records in a generation**, the Space returns `full` for a new ID. It preserves the backlog and still recognizes an exact retry. The replay test exercises this limit. The bridge stops on a rejected publication.
- **After a generation change**, the original cursor-only observer preserves its old checkpoint and reports `resync`. The [full-state replica](replica.lua) downloads a snapshot and follows subsequent writes automatically.
- **After worker exit**, the replacement needs the same journal. Each new test creates a separate Space. Recovery checks framing and valid transitions but cannot detect every possible storage error. These tests cover process death on a single Mac. Power loss, disk failure, automatic discovery of a moved service, replication and transactional observer side effects remain outside the experiment.
