# Catching up after compaction

A returning replica needs a consistent view and the cursor that belongs to it. In this experiment B left at 5, downloaded the state at 8 and then applied 9 through 13 in order. Events 6 through 8 had already taken effect in the snapshot. Their individual edit history was discarded. The three immutable recovery facts from the four-CPU guest remain individually readable in the final state.

## Reproduce

Use the [hosted Space prerequisites](README.md#reproduce) and run from Keel.

```sh
./relief/build.sh
./spaces/check.sh compact tcg
./spaces/check.sh compact hvf
```

Each run prints a directory under `build/spaces/`. Inspect `space.log`, B's local `B.fork`, the review `B.fork.2-15.tsv`, and the final `B`, `slow` and `cold` replicas. The [test](compact.lua) uses independent TCP requests and schedules the interleaving explicitly. A and B are client roles driven by the same Lua test harness. The guest, supervisor and serving worker run in separate processes.

Six runs per accelerator passed. Each included a worker kill during copying, an interrupted download, two compactions, a merge race and a [cold reopen](verify.lua). All twelve runs ended with byte-identical replicas at 17.

## The two boundaries

1. **Freeze.** `compact 1 begin` records the boundary in the current journal. The [server](space.lua) retains immutable row references at cursor 8, opens generation 2 and accepts new writes at 9. A stale operation receives `resync 2`. A keeps writing with the new generation. New work remains durable in the current journal.
2. **Install.** Each `compact 2 step` copies one frozen row to a candidate file. The final step seals the snapshot, includes the subsequent publications, syncs the candidate and renames it over the current [journal](journal.c). The old and new descriptors are locked across the rename. A worker death before installation leaves the original journal authoritative. Replay reconstructs the boundary and starts copying again.

The test kills the worker after write 9 has synced and before it replies. The retry gets `seen 9`. While B is downloading, A updates a row B has yet to fetch. Three live guest events arrive while copying progresses. B still gets the old row from the snapshot, then applies the later update once.

The [replica](replica.lua) asks for `snapshot 2 head`, which returns `base 2 8 3` (generation, cursor, row count). Each row request names the same generation. The first request for changes is `next 2 8 * *`. Each returned cursor must be exactly one past the prior cursor. B replaces the old state and cursor together by rename after reaching the end. An interrupted download leaves the old file untouched.

At the second boundary, a slow replica has downloaded only one row of generation 2. The next request returns `resync 3`. The reader discards its partial image, gets the state at 16 and applies 17. This prevents mixing snapshots even when a name has disappeared.

## Offline work stays on a branch

A [mutable record](records.lua) has a name and a version derived from the generation and cursor of its most recent write. The example uses single-token values. An explicit creation carries its originating generation. Changes and deletions name the exact version they observed. A missing target cannot be changed into existence. Reusing the name assigns a new version.

B records the original version, original value and proposed value separately from the authoritative replica. The client compares them with the refreshed state. Only an unchanged base qualifies for a conditional write. The server checks that version again at commit. The review is per record, so a conflict in one edit does not block unrelated edits.

| Record | What happened | Result |
|---|---|---|
| `gone` | A deleted it before the first snapshot | Remains absent |
| `title` | A edited it before and during transfer | B retains its proposal locally |
| `replace` | A deleted it and created another record with the same name | New incarnation survives |
| `race` | A wrote after B compared versions | Server declined the stale change |
| `safe` | A left the base unchanged | B's edit committed at 15 |

The second merge attempt uses the same branch identity. B recognizes its surviving write at 15 and issues no publications. Conflict review files show the original, proposed and current values. The original branch stays intact. There is no automatic merge of divergent text or offline creation of absent records.

## Limits

- The server serializes commands. Publishers can make progress between copy steps. Freezing and sorting the row references, and the final sync and rename, each occupy the worker. A generation accepts eight new events before requiring another compaction. The test explicitly drives each step.
- Immutable facts remain in the snapshot. Compaction reduces overwritten and deleted state. It cannot bound an ever-growing collection of distinct facts. A consumer needing every historical transition would need an archive or an explicit retention policy.
- Retries within a generation retain their ID index. Old-generation requests are rejected. Never blindly relabel an old publication with the current generation. The fork merger handles edits to existing records and requires a stable branch ID.
- These tests cover process death and reconnects with one authority on one Mac. They do not establish power-loss durability, cross-host consensus, or bounded catch-up if new generations continually overtake a slow reader.
