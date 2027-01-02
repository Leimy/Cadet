# Keel IPC before and after TLB retention

On the ten-core Apple M5 laptop, one busy client/server pair now completes **3.33 million round trips/s** on a four-vCPU guest. Ten pairs together deliver **1.44 million/s**. The global trap lock still serializes dispatch. Renderers spend much more time computing between traps.

## Seal, share and fork a buffer

A producer fills a 2 MiB buffer on the last CPU. It migrates to CPU 0 and seals revision 1. Now revision 2 is immutable. Init maps it into independent readers, starts them together and lets one edit a fork. The producer can exit before a single reader runs.

```text
Sealed revision 2        512 × 4 KiB pages
       ├── reader A      read-only mapping of the same block
       ├── reader B      read-only mapping of the same block
       └── editor        read-only mapping + private changes
                             page 251 → one private 4 KiB page
                             other 511 pages → revision 2
```

Keel knows only the block, its revision and mapping rights. The [guest Space](board/page_spaces.adb) uses page numbers as keys. `Fork` starts a new draft with no changed pages. `Get` uses the private page when present and the original otherwise. `Put` checks the draft head before copying a page on its first edit. Later writes to that page reuse the copy. A stale edit fails even if an actor has discarded one fork and started another.

This is explicit copy-on-write through a Space API. A direct store to the parent faults, including from the editing actor. Each actor has room for four changed pages in its private data area. A fifth distinct page needs more capacity. Each actor keeps one active draft. This experiment has one pinned parent per boot and no journal, persistence or desktop REPL binding. To publish an edit and fork it again, see [revision trees](#seal-a-fork-and-reclaim-pages).

From a built checkout on an Apple silicon Mac supporting ten vCPUs, run the [Fennel harness](revisions.fnl).

```sh
./mac/board.sh
./mac/ipc-build.sh
./fnl mac/revisions.fnl 15
./fnl mac/revisions.fnl 15 --report
```

The report reuses 45 recorded boots. Per-boot times are in `build/vz/ipc/revisions.csv`. The [EL0 test](board/revision_trial.adb) measures the seal and the complete batch of grants before launching readers. The scan column is the slowest concurrent reader's full verification of 262,144 words. Fork and repeat-edit times average 4,096 operations per boot. The first-edit column includes starting a fresh fork for each of the 512 possible pages and copying exactly that page. These are warm, preallocated operations. The 24 MHz counter measures whole loops. Individual nanosecond timings are amortized estimates.

Median of 15 boots per configuration on the Apple silicon laptop.

| vCPUs | Readers | Seal | Grant all | Slowest scan | Fork | Fork + first edit | Repeat edit |
|---:|---:|---:|---:|---:|---:|---:|---:|
| 4 | 2 | 0.792 µs | 0.375 µs | 125.7 µs | 1.50 ns | 143 ns | 2.75 ns |
| 4 | 3 | 0.625 µs | 0.542 µs | 177.0 µs | 1.50 ns | 148 ns | 2.75 ns |
| 10 | 9 | 0.792 µs | 1.500 µs | 181.4 µs | 1.58 ns | 158 ns | 3.07 ns |

The nine readers share one physical payload. Their page tables, code, private scratch space and scheduling still cost memory and CPU. Sealing and granting exclude actor creation, reading the data, network I/O and durable storage.

The original writer attempts a direct store on the CPU that previously had write access. Another actor attempts a read after inheriting a vacated slot without a grant. A reader attempts a direct store. All three must fault. The editor checks every word in a draft after 4,097 writes to one page. All readers check the original again, and a fresh reader verifies it after the others have exited. See [the proof scope](../VERIFICATION.md#immutable-buffer-revisions).

## Seal a fork and reclaim pages

Suppose two actors start from the same 2 MiB image. One publishes a change to page X. Another forks that result and edits Y. A third changes a different word on X. Which pages can we free if the first two revisions close?

```text
Root ─┬─ A  X[0] = 42 ─── B  Y[7] = 55 ─── D  X[1] = 99
      └─ C  X[0] = 73
```

D sees both 42 and 99 on its copy of X. It still shares B's physical page Y. C has an independent X. These four descendants together use four extra 4 KiB payload pages. Each client also needs a directory page and its ordinary actor resources.

In the [guest trial](board/tree_trial.adb), a reader on another CPU holds A while the issuer drops A and B. That reader alone keeps A's X alive. The issuer can reuse X after collecting the reader. It must keep Y until D closes. A late drop of A cannot release the new occupant of its slot.

The [SPARK issuer](board/page_trees.adb) runs in the initial user actor. It keeps a small map of each revision's visible changes, so looking up a page never walks the ancestry. A fresh editor gets read-only access to the parent and one zeroed output page. It copies the selected page, edits it and exits with `Commit`. Only after Keel has retired the editor's mappings does the issuer publish that page. A busy actor keeps its pages. A fault or an exit without a commit discards the draft.

Run on the same built Mac as above. The last command reads the recorded samples without booting any guests.

```sh
./mac/ipc-build.sh
./fnl mac/trees.fnl 15
./fnl mac/trees.fnl 15 --report
```

| vCPUs | Bind and clear | Copy and edit | Collect and publish | Drop | Sum of timed stages |
|---:|---:|---:|---:|---:|---:|
| 4 | 1,334 ns | 1,326 ns | 631 ns | 208 ns | 3.52 µs |
| 10 | 1,377 ns | 1,373 ns | 628 ns | 214 ns | 3.60 µs |

Each column is the median of 15 boot averages on the M5 laptop. Each boot edits a fresh fork of the root 128 times, one actor at a time. The sum is calculated per boot before taking the median. Actor creation, full scans and VM startup are excluded. The [harness](trees.fnl) writes `build/vz/ipc/trees.csv`. These timings measure the single-editor path. Branches, deep forks and simultaneous access are correctness tests.

**Limits.** This is a boot-local experiment with eight slots shared by revisions and active leases, eight reusable data pages and one changed page per editor. The root block stays pinned for the boot. The trusted issuer retains writable mappings to the extra pages. Clients receive mappings, and the issuer keeps the generation-checked handles private. Keel needs no new operation. See [proofs and assumptions](../VERIFICATION.md#revision-trees).

## Merge two forks without copying payload pages

Take a common revision and fork it twice. Each editor changes one page. The [issuer](board/page_trees.adb) checks that both are distinct, sealed, one-key branches of the supplied live revision. A branch can itself be a [same-key merge](#deep-merges-and-automatic-compaction). It publishes a new handle with both parent IDs. A merged revision can itself be the base for new forks.

* **Different pages.** Keep the left directory and substitute the right fork's changed frame for that key. This touches only directory metadata.
* **Same page.** A fresh SPARK actor compares 512 unsigned 64-bit words against the common base. For each word, keep the left value if both agree or only the left changed. Select the right value if only the right changed. If both changed it differently, return the first conflicting word offset and publish nothing.

For example, the two editors start with the same page.

| Word | Base | Left | Right | Merged | Read from |
|---|---:|---:|---:|---:|---|
| 0 | 42 | 42 | 42 | 42 | Left |
| 1 | 10 | 99 | 10 | 99 | Left |
| 63 | 20 | 20 | 763 | 763 | Right |
| 64 | 30 | 30 | 764 | 764 | Right |

A **64-byte bitmap** selects the source of each word. Both physical pages stay pinned while the mixed view needs them. A subsequent editor can read through the bitmap and materialize the page on its first edit. In the [trial](board/tree_trial.adb) even a full eight-frame pool permits the merge. Closing both parents leaves a readable result. Closing the final reference releases both frames.

The [same harness](#seal-a-fork-and-reclaim-pages) runs 128 merges of each kind per boot. Medians of 15 boot averages per guest size on the M5 laptop follow.

| vCPUs | Different pages | Different words on one page | Conflict at word 511 | Plain read | Mixed read |
|---:|---:|---:|---:|---:|---:|
| 4 | 0.434 µs | 7.46 µs | 7.27 µs | 1.75 ns | 1.95 ns |
| 10 | 0.447 µs | 7.86 µs | 7.62 µs | 1.75 ns | 1.95 ns |

Both same-page timings include actor creation, read-only mappings, comparison and collection. The two forks already exist. Successful merge timings include publication and exclude dropping the result. Read times are amortized per word over 128 sequential scans of one hot page. This measures one issuer with a reader holding the base on another CPU. It does not measure parallel merge throughput.

**Costs and limits.** Zero-copy applies to payload pages. The issuer still copies metadata, reserves selector space for each frame, and spends CPU time on comparison. Ordinary fork/edit/publish/drop rose from 2.83 to 3.52 µs on four vCPUs between the earlier and current builds. The runs were separate, so this is a rough comparison. A mixed page is accessed through `Page_Trees.Read`. It has no single contiguous pointer. Clients can inspect both read-only frames directly, so the selector cannot hide data. Only use this policy when clients may read both versions and independent words are meaningful. Records with cross-field constraints need their own merge rule. See [verification](../VERIFICATION.md#merging-revision-trees).

## Deep merges and automatic compaction

A merge keeps a flat page directory and two parent IDs. It never walks an ancestry chain to read a word. This gives a hierarchy **no fixed depth limit** apart from the generation counter. The experiment still has eight live slots and eight overlay frames. Old handles must be closed as the calculation advances. The IDs alone cannot restore an old snapshot.

The [guest trial](board/deep_trial.adb) tested three shapes.

* **A chain of 4,096 generations.** Fork the latest result twice, edit two words, merge and close the three old handles. Two payload frames remain live between generations. The final reader checks all 262,144 words.
* **512 independent leaves.** Fork the original once for each word and fold each new leaf into the previous result against that same base.
* **A four-leaf tree.** Join two mixed results. A selector can name two physical sources per key. Before a wider same-key merge the issuer copies each mixed operand into a private spare page. It skips the first reservation when finding the second. Only the final result is installed. A conflict or shortage leaves the inputs untouched. This structural copy is independent of the cost policy.

The common base must stay live during a merge. Same-key results can keep merging against that base. A result covering different keys can start another generation of forks. This is a bounded working set, with no persistent history or automatic discovery of a common ancestor.

### When is a copy worth it?

Each new read-only mapping of a mixed page pays for an extra frame grant and its selector. [Page_Trees](board/page_trees.adb) counts those mounts per generation and physical primary frame. After `ceil(copy cost / extra mount cost)` mixed mounts, it copies before the next one. It charges no rent for repeated reads inside an already mounted actor. This online rule cannot predict when the last reader will arrive.

The issuer fills one spare 4 KiB frame, then redirects future mappings of the same revision. Existing leases keep their original frames until collection. With no spare it continues to serve readers and retries later. `Price` sets both estimates in matching units and resets the counters. Zero disables cost-based copying. The initial estimates are 1,024 ns and 140 ns from a laptop pilot. The benchmark recalibrates on each boot using paired mixed and compacted mappings, disabling the policy if it finds no premium.

From a built checkout on a ten-core Apple silicon Mac, the last command reads the saved trials.

```sh
./mac/ipc-build.sh
./fnl mac/depth.fnl 15
./fnl mac/depth.fnl 15 --report
```

| Median of 15 boot averages | 4 vCPUs | 10 vCPUs |
|---|---:|---:|
| First 128 generations, per level | 23.23 µs | 22.81 µs |
| Last 128 generations, per level | 22.58 µs | 22.53 µs |
| All 4,096 generations, per level | 22.75 µs | 22.42 µs |
| Copy and redirect one page | 0.937 µs | 0.938 µs |
| Keep both references, per mount | 1.172 µs | 1.173 µs |
| Automatic policy including copy, per mount | 1.048 µs | 1.049 µs |

A level includes creating both editors, editing, merging, collecting and dropping old handles. The last two rows measure only the mount stage for 128 successive readers of one mixed page. Automatic compaction lowered that cost by about 11%. It triggered on mount eight in 25 of 30 boots, with observed triggers from five to 22. Retain ran first, so warm-up and calibration noise may affect the comparison. See [proofs and limitations](../VERIFICATION.md#compacting-merged-pages).

### How expensive is an actor on a Space?

| Two reads and value checks | 4 vCPUs | 10 vCPUs |
|---|---:|---:|
| Create a fresh actor | 3.38 µs | 3.45 µs |
| Bind a compacted page and the sealed block | 1.02 µs | 1.03 µs |
| Run and exit | 0.42 µs | 0.42 µs |
| Collect and release lease | 0.73 µs | 0.79 µs |
| Whole fresh cycle | **5.62 µs** | **5.70 µs** |
| Resume an attached actor, check and yield | **0.297 µs** | **0.296 µs** |

The [Fennel harness](depth.fnl) records 128 operations per boot in `build/vz/ipc/depth.csv`. Each column uses its own median. The warm timing excludes one-time setup and final collection. The same CPU runs the caller and worker. There is no socket traffic, request parsing or response transmission in this test.

The [board layout](../kernel/initial/regions.ads) reserves 32 KiB of data, 16 KiB of stack and 12 KiB of translation tables per actor slot. The [creation path](../kernel/initial/entry.S) initializes the private data and stack. Each reader also uses one of the issuer's 4 KiB manifests. Code and the 2 MiB site image can be shared. These are preallocated capacities, excluding kernel records and application buffers.

The [HTTP experiment](../net/web/README.md) serves a read-only website with one long-lived SPARK HTTP actor. A separate TCP actor manages eight connections. The first accepted request bytes select the page. A partial request retains its revision while a new one can see a later publication. Once HTTP has rendered a response, the TCP cache handles retries. The pool holds nine small snapshots in the actor's private memory. The guest Fennel actor edits the site through a separate pair of message pages. After a journal commit, the guest storage actor copies the published value through a pre-mapped read-only channel to HTTP. Reboot recovers that same revision from the guest disk. The [desktop stack](../net/STACK.md#transport-status) continues to use UDP.

## Who can write after publication?

[The ownership experiment](board/buffer_trial.adb) uses one producer and one consumer in separate address spaces. Keel gives them one of three capabilities at boot. A read-only peer mapping supports either a single mailbox or a ring. A register endpoint carries one 64-bit value in each direction. An exclusive mapping lets the current owner transfer the entire buffer to its peer.

**Median of nine boot means, in microseconds per completed message** on the Apple silicon laptop. Same CPU uses guest CPU 0 for both actors. Across CPUs uses 0 and 3. Each trial boots four vCPUs. These are throughput costs including payload production, consumption and a checked sum. A single ring message can take longer to complete.

| Placement | Mechanism | 8 B | 64 B | 4 KiB | 64 KiB | 1 MiB |
|---|---|---:|---:|---:|---:|---:|
| Same | Mailbox | 0.295 | 0.295 | 0.647 | 5.25 | 69.2 |
| Same | Register | 0.840 | 4.77 | 287 | 4,538 | 72,204 |
| Same | Ring | 0.042 | 0.045 | 0.403 | 5.59 | 65.9 |
| Same | Exclusive move | 1.40 | 1.55 | 1.81 | 6.71 | 65.4 |
| Across | Mailbox | 0.138 | 0.113 | 0.549 | 4.30 | 67.4 |
| Across | Register | 0.851 | 2.96 | 159 | 2,544 | 41,215 |
| Across | Ring | 0.072 | 0.066 | 0.261 | 3.75 | 53.9 |
| Across | Exclusive move | 1.61 | 1.62 | 1.99 | 5.90 | 67.2 |

- **Mailbox.** One outstanding request. The producer publishes a sequence and waits for the corresponding reply. The protocol requires the producer to leave the bytes unchanged. Its mapping stays writable.
- **Register.** Each word passes through a kernel cell with distinct put and get traps. A full send or empty receive returns busy. The receiver sends one sum per complete message. The single-CPU case switches after each request word. The large rows show the cost of streaming through this deliberately small interface. A fused register rendezvous would be a different experiment.
- **Ring.** Eight slots up to 64 KiB, two at 1 MiB. On one CPU a batch shares one run/yield pair. Across CPUs a producer waits only before reusing a slot or draining the window. Writers still have to respect the protocol.
- **Move.** Two handoffs per message, including return. One dedicated 2 MiB block changes hands even for eight bytes. Each handoff clears the source entry, invalidates its ASID across the guest, installs the destination entry and synchronizes the destination ASID. Only the current execution with the current revision can move it. The cost for 256 independent 4 KiB mappings is unknown.

The paired actors spin across CPUs, so these figures spend CPU time while waiting. On one CPU the producer explicitly runs the consumer. Payloads are generated in place and read in full. No disk, network, sleeping wakeup, extra private copy or allocation is timed. The 24 MHz counter times whole loops after one warm batch. The two 1 MiB cross-CPU ranges overlap considerably (mailbox 63.5–89.3 µs, move 65.7–97.3 µs). The data supports using a move for isolation at this size. It doesn't establish a speed advantage.

**Connection to Spaces.** A handoff changes who can write and advances the revision. An old transfer request stays invalid when the block comes back. The receiver can edit the bytes. The [seal experiment](#seal-share-and-fork-a-buffer) preserves a revision while editing a fork. A raw pointer becomes usable again on a later valid grant to the same address. See [what was proved](../VERIFICATION.md#exclusive-buffer-handoff).

From a built checkout run the [Fennel harness](buffers.fnl). This creates disposable VMs and leaves the desktop and Station alone.

```sh
./mac/board.sh
./mac/ipc-build.sh
./fnl mac/buffers.fnl 9
./fnl mac/buffers.fnl 9 --report
```

The last command reuses the recorded boots. The raw means are in `build/vz/ipc/buffers.csv`. Two untimed revocation tests precede the 72 timed boots. The [previous microbenchmark](#what-changed) below used an earlier kernel and a single complemented word.

## What changed

Both versions use separate address spaces and the same IPC protocol. Each active vCPU runs one client/server pair. The client publishes a sequence number, invokes the server with its run right, waits for a yield and checks the complemented word. Each direction has one writer and one read-only peer. Each trip includes two traps, two resumes and the normal grant checks.

Preview 6 discarded the local TLB at every resume. [Keel now retains ASID-tagged translations](../kernel/initial/README.md#translation-lifetime), switches roots before unlocking and invalidates across CPUs when mappings are withdrawn. No new system call or kernel service was added.

| vCPUs | Pairs | Preview 6 p50 ns | New p50 ns | New p95 ns | New p99 ns | Preview 6 million/s | New million/s | New range over 9 boots |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| 4 | 1 | 875 | 292 | 292 | 292 | 1.07 | 3.33 | 3.24–3.37 |
| 4 | 2 | 1,292 | 708 | 833 | 875 | 1.49 | 2.80 | 2.64–2.85 |
| 4 | 4 | 1,958 | 1,167 | 4,000 | 6,417 | 1.95 | 2.51 | 1.55–2.69 |
| 8 | 8 | 2,875 | 1,667 | 8,083 | 14,625 | 1.39 | 1.54 | 1.48–1.59 |
| 10 | 10 | 3,167 | 1,792 | 8,042 | 13,292 | 1.33 | 1.44 | 1.15–1.50 |
| 1* | 1 | 750 | 292 | 292 | 292 | 1.11 | 3.36 | 3.17–3.37 |
| 2* | 2 | 1,250 | 708 | 833 | 875 | 1.48 | 2.78 | 2.72–2.87 |

The first five rows use the unmodified privileged prefixes for each build. The desktop requires four or more CPUs. Starred configurations lower the launcher minimum and replace five early boot instructions in the test image, leaving the measured paths unchanged. All results use macOS 27.2.1 and Virtualization.framework. The two campaigns ran at different times. Throughput sums all clients.

**Tail latency was mixed.** Four busy pairs regressed at p99 from 3.67 to 6.42 µs. At ten pairs p99 improved from 59.29 to 13.29 µs. The ten-pair mean changed less, from 7.30 to 6.94 µs. The virtual CPUs share the laptop with macOS. The latest ten-pair start missed the target by 3.55 ms in one new run. Small throughput differences should be interpreted with the run ranges in mind.

## Two controls on the new code

| Pairs | Mean ns | With resume flush ns | Paired saving ns | Lock acquisition ns per trip | Whole trip with lock probe ns |
|---:|---:|---:|---:|---:|---:|
| 1* | 288 | 835 | 548 | 19 | 317 |
| 2* | 709 | 1,373 | 673 | 293 | 901 |
| 4 | 1,583 | 2,306 | 727 | 1,326 | 1,963 |
| 8 | 5,168 | 5,976 | 743 | 5,310 | 6,099 |
| 10 | 6,938 | 8,919 | 2,099 | 7,083 | 7,897 |

- The [flush control](ipc-variants.fnl) adds local invalidation and its barriers back on every resume. It keeps the new root handoff and all retirement checks. Savings are medians of paired differences in boot means, including refill and contention effects.
- A separate build times both lock acquisitions with the guest counter, checks trap counts and accumulates ticks per CPU. It includes lock instructions, wait time, timer barriers, two extra control traps per window on CPU 0 and any host descheduling during acquisition. At ten CPUs the ratio is about 90% **in this instrumented build**. Instrumentation changes contention. These costs overlap and cannot be added to predict a speedup.

## Other paths

With one busy pair on the standard four-vCPU guest, the counter-only mean was 8.8 ns. An out-of-range notification averaged 137 ns, a valid already-pending notification 139 ns, and run/yield without updating the payload 282 ns. The two notification paths differ by less than one counter tick on average. This does not establish a standalone cost for a capability check.

A separate trial times CPU 0 publishing a sequence and signaling CPU 1 until the receiver observes it. Only this pair is active. It can observe the word before the notification arrives. A 50 µs pause before timing lets the receiver park, with no guarantee it slept. Each test takes 400 samples after 20 warm-ups.

| vCPUs | Back-to-back p50 / p95 / p99 µs | After pause p50 / p95 / p99 µs |
|---:|---:|---:|
| 2* | 3.08 / 3.42 / 5.29 | 6.13 / 8.71 / 10.25 |
| 4 | 3.08 / 3.33 / 4.54 | 6.13 / 8.00 / 10.17 |
| 8 | 3.08 / 3.58 / 5.54 | 6.13 / 8.75 / 10.38 |
| 10 | 3.17 / 4.17 / 4.63 | 6.50 / 8.75 / 10.46 |

The [trial](board/ipc_trial.adb) links the kernel's [grant accounting](../kernel/initial/grants.adb) object into user space. A million calls averaged 1.15 ns per finite debit, 1.39 ns within a periodic window and 3.53 ns with renewal every call on the four-vCPU guest with one active pair. These hot loops include accumulation. They exclude timer programming, interrupts, scheduling and sponsor bookkeeping.

## Reproduce locally

Use the [source build](README.md) on a ten-core or larger Apple silicon Mac. The runner uses disposable disks, no network and a SPARK user program in place of the desktop. It checks the rebuilt privileged image against the desktop prefix before running.

```sh
./mac/build.sh
./mac/ipc-build.sh
./fnl mac/ipc.fnl 9
./fnl mac/ipc.fnl 9 --report
```

The last command rereads the recorded boots under `build/vz/ipc`. A fresh run overwrites matching samples. Two untimed [mapping tests](../VERIFICATION.md#translation-retirement) precede nine sweeps rotating the order of sizes and variants for 153 measurement boots. Each phase warms up 128 times per pair and targets a shared 20 ms window. The rate includes histogram and loop work through the last finish. Latency brackets individual operations without subtracting counter overhead.

The 24 MHz counter resolves about 41.7 ns. Histogram upper bounds advance in steps of 1 tick through 255, 16 through 1,791 and 256 through 13,823, then overflow. Each statistic is the median across boots after pooling pairs within each boot. The historical Preview 6 measurements used the earlier harness and kernel at `3cdaab0`. The new runner compares the current build with its controls.

The first 128 KiB of `desktop.img` had the following SHA-256 digests on this machine.

| Image | Digest |
|---|---|
| Preview 6 | `2a576a777553be0c46fba439639d0f348b6e975c7da5b46bf526597aee4c250b` |
| Retaining translations | `b03d78b68bb7208c840fd4b8cebf5b6b770ba378f587e7010f08a7600afd43b0` |
