# Run a native clerk from a program Space

A clerk multiplies `units` by `rate`. You can change **which clerk** runs and **whose quote** it sees independently, without rebuilding or rebooting the guest. The native guest loads [four network actors](net/STACK.md#use-the-repl-and-the-nic-together) first. The same ELF loader protocol then admits clerks over the serial link.

This guide covers the **clerk and network guest** opened with `(c.connect :hvf :native)`. Its [C dispatcher in user space](native/scheduler.c), loadable policies and checkpoint recovery belong to that profile. To use the same network actors with the single initial actor kernel, see [the network profile](net/STACK.md#run-the-stack-on-the-desktop-kernel). For the live desktop, see [loading a drawing program](display/README.md#load-a-utc-clock-without-rebooting) and [stealing queued work in SPARK](kernel/initial/README.md#can-work-continue-without-cpu-0).

## Build once

From the Keel directory, use the [cross toolchain](README.md#reproduce-on-apple-silicon), QEMU and the system SQLite development headers. The build creates the guest, runtime and storage worker. It also links the sample clerk as a separate file, `build/native/clerk.elf`.

```sh
./native/build.sh
./spaces/repl.sh --fresh
```

A fresh REPL uses a disposable collection under `build/spaces`. Use `./spaces/repl.sh` without `--fresh` to keep using your normal collection. The example assumes unused names and an empty `main`.

## Choose how many CPUs to boot

Use `(cadet.connect :hvf :native 10)` for ten virtual CPUs. Pick 4–36, subject to host support. Omitting the count uses [the default](README.md#choose-a-cpu-count) from `CADET_CPUS` or four. With a custom ledger use `(cadet.connect :hvf :native "build/storage/orders.sqlite" 10)`. Disconnect before choosing another size. The storage worker records the original CPU count by boot ID, so `cadet.collect` reports the original `cpus` and final `cpu` even after a restart.

All CPUs get a resident user-space dispatcher. The eight concurrent clerk slots and four network actors stay the same size. [Try two guests over UDP](net/PAIR.md) or read [who pays for CPU time](BUDGETS.md).

## Choose code, data and settings

A **Space** is a named, versioned collection of records. A **fork** starts with a snapshot and keeps its own edits. A **binding** gives an actor a local name for a Space. A binding resembles an environment variable because the launcher can change what the program sees without recompiling it. The value of a binding is a reference to a Space. One such Space can hold many settings.

```text
worker/program ──► clerk    arch=aarch64   elf-aarch64=elf-…
worker/work    ──► quote    units=7        rate=6
worker/env     ──► laptop   arch=aarch64   (optional)
user/work      ──► main     units=7        rate=6
```

**Start here in every new collection.** In Fennel, `:clerk` means the string `"clerk"`. A new collection has no program under that name. `cadet.clerk` creates the program Space, chooses AArch64 and copies the sample executable into the collection. Calling it again preserves the installed executable.

```fennel
(cadet.clerk)
(cadet.show :clerk)
```

The manifest contains `arch` and `elf-aarch64`. The latter is an object name. The original build path can go away. To do the installation manually in another empty collection, the equivalent steps are `(cadet.new :clerk)`, `(cadet.put :clerk :arch :aarch64)` and `(cadet.executable :clerk :aarch64 "build/native/clerk.elf")`. Use `executable` explicitly to publish a new version.

Now fork the data and give the worker its two required bindings. The worker calls its input `work`. You decide which fork that means.

```fennel
(cadet.put :main :units 7)
(cadet.put :main :rate 6)
(cadet.fork :main :quote)
(cadet.bind :worker :program :clerk)
(cadet.bind :worker :work :quote)
(cadet.bindings :worker)
```

Boot once with `:hvf` on Apple Silicon or `:tcg` for emulation. The connection reports the ledger path. Give the sponsor 100 ms of credit under deposit ID `:initial`. Repeating the same deposit ID and amount is safe. The 50 ms in `spawn` is a ceiling for this job. Cadet reserves the full amount before dispatch and returns unused credit on settlement.

`spawn` pins the selected ELF and input versions and returns a ticket. Without an explicit request name the ticket contains a generated ID. `collect` without an ID waits for the session's sole outstanding reply, checks the versions and writes a successful answer to the selected fork. Rebinding affects the next dispatch.

```fennel
(cadet.connect :hvf :native)
(cadet.deposit :billing 100 :initial)
(cadet.spawn :worker :billing 50 :invoice)
(cadet.collect)
(cadet.show :quote)
(cadet.show :main)
(cadet.reads :quote :total)
```

The quote now has `total=42`. Main still has just the inputs. A typical read set looks like this.

```fennel
{:units "1-1" :rate "1-2" "@clerk:arch" "1-1" "@clerk:elf-aarch64" "1-2"}
```

The first two versions are the records the native actor actually requested. The other two identify records used to select the program in a different Space. Replacing the program or changing a used input while the job runs makes collection stale. Changing them later can block a merge. The version `"0-0"` means a key was absent and had no known deletion. Adding a previously missing selection key can also change the decision.

## Run two clerks concurrently

The [complete example](native/parallel.fnl) sets up two forks, runs two clerks, exhausts one sponsor's grant and checks for stale writes. From the Keel directory after the build, run

```sh
CADET_ACCEL=hvf ./spaces/repl.sh --fresh native/parallel.fnl
```

For an interactive run start a separate `./spaces/repl.sh --fresh`. Actor `:a` will call its program `:long` and work on `:quote`. Actor `:b` will call `:short` and work on `:estimate`. Both programs multiply the units by the rate. The examples deliberately spend about 190 ms and 40 ms between reading the two inputs so you can see overlap.

```fennel
(cadet.put :main :units 7)
(cadet.put :main :rate 6)
(cadet.fork :main :quote)
(cadet.fork :main :estimate)
(cadet.put :estimate :rate 8)
(cadet.new :long)
(cadet.new :short)
(cadet.executable :long :aarch64 "build/native/long.elf")
(cadet.executable :short :aarch64 "build/native/short.elf")
(cadet.bind :a :program :long)
(cadet.bind :a :work :quote)
(cadet.bind :b :program :short)
(cadet.bind :b :work :estimate)
(cadet.connect :hvf :native)
(cadet.deposit :red 500 :initial)
(cadet.deposit :blue 500 :initial)
```

Submit the two requests **as one form** so the first clerk can still be running when the second arrives. The last argument names the request. Each `spawn` waits for admission to the guest. The storage worker continues to receive completions as you type.

```fennel
(do
  (cadet.spawn :a :red 250 :first)
  (cadet.spawn :b :blue 125 :second))
(cadet.collect :second)
(cadet.collect :first)
(cadet.balance :red)
(cadet.balance :blue)
```

Expect 56 in `:estimate` and 42 in `:quote`. The parent stays unchanged. With multiple outstanding IDs, plain `(cadet.collect)` asks you to specify one. Up to eight contexts are available. A ninth admission waits for a free context. Completed jobs can stay uncollected in SQLite.

### How to tell whether they ran together

Look for the same `boot` and different `cpu` and `asid` values. The larger of the two `started` timestamps must be less than the smaller `finished` timestamp. The difference divided by `frequency` is the overlap in seconds. The script checks this directly. These are guest counter intervals. They include time when the host deschedules a virtual CPU. Short jobs can finish before the next image arrives.

Each receipt reports `spent` and `returned` ticks. Their sum equals that job's grant. The ledger rounds the charge up to whole nanoseconds and caps it at the grant even if the timer interrupt arrives late. To test this, submit the pair again with new IDs, giving the short clerk only 5 ms.

```fennel
(do
  (cadet.spawn :a :red 250 :again)
  (cadet.spawn :b :blue 5 :tiny))
(cadet.collect :tiny)
(cadet.collect :again)
```

The short clerk reports `exhausted` and leaves its previous answer alone. The long clerk keeps its own deadline. The [EL0 scheduler](native/scheduler.c) assigns CPUs, and [Keel](kernel/README.md#who-picks-a-cpu) enforces isolation and charging. Supervising a redirect still needs the connection to itself. Collect outstanding clerks before starting that exchange.

<a id="eight-clerks-on-four-cpus"></a>

## Eight clerks across CPUs

Use `spawn-all` to make a group ready together. Ordinary `spawn` admits a program immediately. The resident scheduler gives it 10 ms turns on its assigned CPU so a long grant can coexist with device interrupts. With an explicit group the guest finishes loading the images first. That gives even the last clerk a chance to run before the earlier ones finish.

The [eight-clerk experiment](native/eight.fnl) starts from an empty collection. Each worker gets its own fork, sponsor and request ID. They share the same program Space. Each clerk reads the units, spends about 190 ms by the guest clock in a timing loop, reads the rate through the same handle and multiplies. The private rates are 11 through 18, so the answers are 77 through 126.

```sh
./native/build.sh
CADET_ACCEL=hvf ./spaces/repl.sh --fresh native/eight.fnl
```

Prefix the test command with `CADET_CPUS=10` to run the same eight clerks on ten CPUs. The [timeline](native/timeline.fnl) draws one lane per CPU from the saved boot record. Older ledgers default to four lanes.

For an interactive run open `./spaces/repl.sh --fresh`. Install the example program and set two inputs before creating the workers. Each worker's `work` binding selects a different copy of those inputs. The program binding selects the same code for all eight.

```fennel
(cadet.new :metered)
(cadet.executable :metered :aarch64 "build/native/long.elf")
(cadet.put :main :units 7)
(cadet.put :main :rate 1)
(cadet.connect :hvf :native)
(do
  (local group [])
  (for [i 1 8]
    (local worker (.. :worker i))
    (local fork (.. :quote i))
    (local sponsor (.. :account i))
    (cadet.fork :main fork)
    (cadet.put fork :rate (+ 10 i))
    (cadet.bind worker :work fork)
    (cadet.bind worker :program :metered)
    (cadet.deposit sponsor 500 :initial)
    (table.insert group [worker sponsor 250 (.. :job i)]))
  (cadet.spawn-all group))
(cadet.collect :job8)
(cadet.balance :account8)
(cadet.jobs)
```

Each row contains the actor, sponsor, cap in milliseconds and optional request ID. Supply one to eight rows. The call returns one ticket per row in submission order. Existing live work drains before the group loads. Funding, retries and publication remain independent. An unfunded member stays pending while its peers proceed. If a REPL drops during submission, the worker releases the members it has admitted. A failure of the storage worker itself can still leave an unresolved hold.

### Reading the bill

A **grant** is the maximum this job may spend across all CPUs. A **slice** is one uninterrupted turn. The default [user-space scheduler](native/scheduler.c) asks for 10 ms turns. For a group it rotates the placement. Keel arms a local timer for the lesser of the request and the job's remaining credit. After a timer stop the selected CPU resumes the same register frame. The credit stays with the ticket.

- `slices` lists the CPU, start, finish and charged ticks of each turn. `cpu` on the receipt is the final CPU. `migrations` counts changes between consecutive turns.
- `spent` is the sum of charged ticks. `returned` is whatever remains. The ledger rounds the aggregate debit up to nanoseconds once. Timer overshoot can lengthen a turn, but the grant remains a hard cap on the total bill.
- `finished - started` includes gaps between turns. A clerk can take 190 ms by the guest clock and use only about 100 ms of its sponsor's credit. Guest counter measurements can include delays imposed by the host while the clerk owns a virtual CPU.
- Compare individual slice intervals when checking concurrency. Two complete job lifetimes can overlap even on one CPU. The test checks for conflicting intervals on every CPU, as well as for a common period with all eight jobs live.

The example prints its ledger path. To view a timeline, replace the input path below with that path. Open the resulting HTML locally and select a sponsor to highlight its CPU changes.

```sh
./fnl native/timeline.fnl PATH/sponsors.sqlite > build/native/eight.html
```

Slice histories and charges survive a REPL restart. A running register frame lives only in the guest. The [verification notes](VERIFICATION.md#time-slicing-and-migration) distinguish the model checks, proofs and guest measurements.

## One scheduler per CPU

A clerk and the program deciding its next turn do different jobs. Even with a single shared scheduler, clerks could run together on different CPUs. The bottleneck was deciding **what runs next**. A slow decision held the shared policy's lock. The other CPUs could finish their current turns but had to wait to ask for another one.

Each CPU now has its own resident dispatcher. Install local policies to give each CPU a private scheduler, sponsor, decision deadline and standby. Several instances may use the same program Space. Each has separate memory, saved registers and CPU credit. If CPU 2's scheduler hangs, CPU 2 retries the pending choice with its own backup. The other CPUs can keep scheduling.

On larger guests you can target any online CPU. The loadable policy pool has room for ten active or standby programs in total, including shared ones. An extra slot stays available to stage a replacement. A new installation returns `full` before holding credit if the pool is full. A CPU with no custom policy can always run the resident dispatcher.

Try `CADET_ACCEL=hvf ./spaces/repl.sh --fresh native/smp.fnl` to watch a funded policy on CPU 35 send a clerk back to CPU 0. [This test](native/smp.fnl) also fills the policy pool, replaces an installed policy and reopens the original bill on a five-CPU guest. Prefix the command with `CADET_SWEEP=1` to check for common untimed waits on all 33 guest sizes first.

### See it happen

```sh
./native/build.sh
CADET_ACCEL=hvf ./spaces/repl.sh --fresh native/percpu.fnl
```

[The example](native/percpu.fnl) starts eight clerks. A test policy deliberately spends about 4 ms making each successful choice to make the overlap easy to see. CPU 2 gets a program that loops forever. Its timer fires after a 60 ms allowance. Only its backup should be billed. All three peers must **start a decision, finish it and start its clerk** during the stalled call. A clerk that was already running at the beginning of the stall does not count. The demo installs four local pairs. Other CPUs use one shared forward policy. Choose an initial clerk CPU with `CADET_STUCK_CPU` (0 through the last CPU on guests up to eight, 1 through 8 on larger guests). With more CPUs than clerks, some CPUs may sleep through the entire run.

Use the ledger path printed at the end to draw the timeline.

```sh
./fnl native/timeline.fnl PATH/sponsors.sqlite > build/native/percpu.html
```

Open the HTML locally. Stripes mark scheduler calls, including the red stalled call. The dashed line on one CPU marks its takeover. Colored blocks are clerk turns. Select a clerk sponsor to follow its migrations, or select **Color by scheduler** to see which policy issued each turn. Times come from the guest counter. The guest can measure overlapping execution intervals, but the Mac controls when each virtual CPU gets physical CPU time.

### Set up the four policies yourself

In `./spaces/repl.sh --fresh`, save the programs first. This example targets CPUs 0–3 on any supported guest. The loop creates two accounts for each of those CPUs and installs both programs. Other CPUs retain the resident policy. The arguments after the CPU number are the program Space, sponsor, total grant in milliseconds and decision deadline in milliseconds.

```fennel
(cadet.connect :hvf :native)
(each [_ name (ipairs [:visible :stall :forward])]
  (cadet.new name)
  (cadet.executable name :aarch64 (.. "build/native/" name ".elf")))
(for [cpu 0 3]
  (local ops (.. :ops cpu))
  (local spare (.. :reserve cpu))
  (cadet.deposit ops 200 :initial)
  (cadet.deposit spare 100 :initial)
  (cadet.scheduler-on cpu (if (= cpu 2) :stall :visible) ops 200 60)
  (cadet.backup-on cpu :forward spare 100 20))
```

Run the worker setup and group from [Eight clerks across CPUs](#eight-clerks-across-cpus), omitting its `cadet.connect`. Collect all jobs and inspect the local receipts.

```fennel
(for [i 1 8] (print (. (cadet.collect (.. :job i)) :value)))
(cadet.schedulers)
(cadet.balance :ops2)
(cadet.balance :reserve2)
(for [cpu 0 3] (cadet.scheduler-on cpu))
(cadet.schedulers)
```

After promotion, `:ops2` should have 140 ms available. The standby's reservation stays held while it is active. The final loop retires the four pairs and settles the remaining holds. Each scheduler receipt identifies its `cpu`. Match its `epoch` to each clerk slice's `policy`. The interval `decision_start` to `decision_end` belongs to the scheduler. The interval `started` to `finished` belongs to the clerk. For a failed decision, use `last_start` and `last_ticks` on the scheduler receipt.

| Command | Effect |
|---|---|
| `(cadet.scheduler-on 2 :visible :ops2 100 5)` | Replace just CPU 2's primary at a decision boundary. Preserve its standby. |
| `(cadet.backup-on 2)` | Disarm CPU 2's waiting standby. An already promoted policy keeps running. |
| `(cadet.scheduler-on 2)` | Retire CPU 2's pair and clear the local override. |
| `(cadet.scheduler :forward :ops 100 5)` | Share a single instance and grant among CPUs without local overrides. These decisions serialize. |
| `(cadet.scheduler)` | Retire only the shared pair. Local overrides remain in place. |

A CPU with no override uses the shared policy if installed, otherwise its resident dispatcher. If both local policies fail, that CPU stays on resident dispatch until explicitly reconfigured. The other CPUs retain their policies. By default a clerk queued for the affected CPU waits for its recovery. A group can opt into [work stealing](#work-stealing). Disconnecting drains admitted jobs and retires every pair.

## Work stealing

Suppose CPU 1 has run your clerk for 10 ms. The timer interrupts it after it reads `:units`. Its next turn is waiting for CPU 2, whose scheduler gets stuck. CPU 0 is idle. Can CPU 0 finish the quote before CPU 2 recovers?

A **queue** here is a set of slots marked with a preferred CPU. A **steal** means another CPU wins the right to run one of those turns. The clerk keeps the same address space, stack, saved registers, work handle, recorded reads and grant. There is no copy of the clerk and no second launch. Even CPU 1 can take the turn back. That counts as a steal without a migration.

### Try it

From the checkout, build and run the [complete example](native/steal.fnl) at the [configured CPU count](README.md#choose-a-cpu-count). Use `tcg` in place of `hvf` for emulation.

```sh
./native/build.sh
CADET_ACCEL=hvf ./spaces/repl.sh --fresh native/steal.fnl
./native/race.sh hvf
```

The first example binds a clerk to a fork with 7 units at a rate of 6. CPU 2's scheduler loops on the second turn. Its deadline is 60 ms. The test requires an idle peer to **start and finish that turn during the stalled call**, then checks the answer, the failed claim and the bill. To inspect the actual run, substitute the printed ledger path below and open the HTML. Select a gold-edged block to see who won.

```sh
./fnl native/timeline.fnl "PATH/sponsors.sqlite" > build/native/steal.html
```

In your own connected session, use a fresh request ID with a bound worker and a funded account. The second argument sets the minimum wait for every turn in the group, including the first.

```fennel
(do
  (cadet.spawn-all [[:worker :billing 250 :invoice]] {:steal-ms 3})
  (local r (cadet.collect :invoice))
  (print r.value r.steals r.claim_misses r.charge_ns)
  (each [n s (ipairs r.slices)]
    (when s.stolen (print n s.source s.cpu s.generation s.miss_mask))))
```

Choose a whole number from 1 to 250 ms. An idle dispatcher first looks for ready local work, then offers one sufficiently old remote turn to its own scheduler. Queue age alone is enough. A healthy busy CPU can lose a turn too. A shorter wait can save latency at the cost of more competing decisions. Omit the option for the original placement rules. Single `spawn` requests and supervisor operations remain outside the experiment.

### What if both CPUs say go?

Each dispatcher saves the generation it saw **before** asking its scheduler. Keel accepts a matching generation once, with an atomic compare-and-exchange. Only the winner restores the frame. A late answer cannot take a newer turn, even if the clerk has already landed back on the same queue. Only the winner records a billed interval and chooses the next queue. The loser records a miss against the old turn and looks for new work.

| Receipt | Meaning |
|---|---|
| `source`, `cpu`, `stolen` | Preferred CPU, actual CPU and whether they differ |
| `queued_at`, `started`, `finished` | Guest ticks at placement, resume and stop. Only the last two determine the clerk debit |
| `generation` | One offer of this guest slot. It advances across turns and slot reuse within this boot |
| `miss_mask` | One bit per CPU whose claim lost. A value of 4 means CPU 2 lost |
| `steals`, `claim_misses` | Total stolen turns and total rejected claims. A turn can have several losers or none |

A scheduler that actually ran still bills its **own** sponsor for that decision, even if someone else wins. A missed claim adds zero clerk ticks. The transport keeps the log until all dispatchers holding old decisions let go. The clerk can finish before the slow decision returns, while collection can still wait for its deadline.

The [race test](native/race.fnl) uses a separate image with a [user-mode barrier](native/race.h). It releases the local dispatcher and one peer toward the same generation at a common counter value. The build compares the linked kernel bytes of both images. Either contender may win. The test requires one rejection per race, checks reuse of the same slot and exhausts the final grant. This tests contention on one saved frame. For a CPU that stops during a running turn, see [recovering a running clerk](#recovering-a-running-clerk).

## Recovering a running clerk

A **queued** clerk has a saved frame that another CPU can claim. A **running** clerk has already consumed that offer. Some of its newest state might exist only on the missing CPU. Reading its live stack would also be unsafe if that CPU woke up and wrote to it.

For a protected turn, Cadet keeps a checkpoint from **before** the turn began. If the CPU disappears, the other CPUs can revoke its right to finish the turn and replay from that checkpoint. The old execution may still have instructions left to run. It has no way to change the replacement's memory, publish a reply or charge the clerk again.

### Try a missing CPU

From the checkout, run the following with the [toolchain](README.md#reproduce-on-apple-silicon) available. The second command builds and checks the hosted REPL. Use `tcg` for emulation.

```sh
./native/build.sh
./spaces/repl.sh --check
./native/outage.sh hvf
```

The [experiment](native/outage.fnl) boots a separate four-CPU QEMU image. Its [test entry code](native/outage.S) intercepts a marked clerk trap **before Keel processes the read or reply**. This puts the disappearance at a reproducible point while the grant is active. The test never powers off a physical Mac core. The ordinary guest has the recovery mechanism and omits this injection code.

| What happens | Required outcome |
|---|---|
| The first turn disappears | Execution restarts with the entire original grant. The result is 36. |
| A read stalls for 100 ms after a timer stop | A peer resumes from a checkpoint with the earlier units read. The original CPU's delayed read is discarded. The result is 42. |
| The original CPU returns a damaged answer of −999 | The replacement has already computed 48. The old reply cannot change the fork or the bill. The CPU can run fresh work. |
| The grant is only 70 ms | Earlier turns still count. The replacement exhausts the remaining credit and publishes nothing. |
| The guest executes PSCI `CPU_OFF` on the running CPU | A peer computes 54. Other jobs continue on the three surviving CPUs. The missing CPU's old memory stays reserved. |

To inspect the guest clock intervals, use the directory printed by the script and open the resulting HTML.

```sh
./fnl native/outage-report.fnl PATH/data/sponsors.sqlite > build/native/outage.html
```

### Protect your own clerk

In a connected native session, use [a funded worker with a program and a work fork](#eight-clerks-across-cpus). The option applies to the whole group. You can combine it with `:steal-ms` or use it on its own.

```fennel
(do
  (cadet.spawn-all [[:worker :billing 250 :protected]] {:recovery-grace-ms 12})
  (local r (cadet.collect :protected))
  (print r.status r.value r.charge_ns r.recovery))
```

Choose a whole number from 1 through 250 ms. The grace period starts at the scheduled end of a turn. With a 10 ms turn and 12 ms of grace, another dispatcher can attempt revocation after 22 ms. A slow host can trigger the same response as a lost CPU. Reaching the threshold only authorizes an attempt. If the original CPU has already stopped the turn, the revocation fails and its stop stands. Omitting the option avoids the checkpoint copies.

A normal receipt has no `recovery` field. On recovery, inspect the following fields in `r.recovery`.

| Fields | Meaning |
|---|---|
| `cpu`, `resumed_on` | The old CPU and the CPU that first ran the replacement |
| `turn`, `generation` | Index of the replayed turn in `r.slices` and the abandoned generation. The replacement has the next generation |
| `started`, `fenced` | Guest ticks from dispatch to observation of the successful revocation. This interval includes waiting |
| `remaining` | Credit in ticks at the checkpoint. It equals the original grant less the earlier committed turns |
| `retired` | Whether the old execution had already stopped when the guest issued this receipt. A later return leaves the historical receipt intact |

**Who pays?** The sponsor pays for completed turns and the successful execution of the replayed turn, subject to the original cap. The abandoned turn contributes zero. The machine owner absorbs that uncertain interval and the cost of copying 32 KiB of data and 16 KiB of stack per protected turn. The actual work done before a CPU disappeared is unknowable. The ledger stores one attempt and rounds its aggregate charge once.

**What can come back?** The old CPU can return to the dispatcher after its stale trap is rejected. Until then, its slot stays quarantined. One permanently lost CPU leaves seven usable clerk slots. A group member that cannot fit returns `busy` without any reservation. Retry the same request ID when capacity is available.

**Limits.** The guest keeps one spare memory bank per protected clerk, so it tolerates one lost running turn per launch. At least one peer must reach its dispatch loop. This covers a clerk executing in user mode with coherent shared RAM, including a pending trap before Keel accepts it. It does not cover a CPU lost during a kernel transition, the checkpoint copy itself, a lost scheduler or a whole guest restart. The checkpoint lives in guest RAM. Only receipts and published data survive reboot. Replay is safe for the current sealed-input, single-reply ABI. External effects such as sending mail would need their own protection against repetition.

## Who pays for the scheduler?

**Each scheduler's sponsor pays for the decisions made by that instance.** The following examples deliberately install one shared policy. The clerk's sponsor pays for the clerk's own turns. The machine owner still supplies the resident EL0 dispatcher, loading, validation, logging and emergency scheduling. Those costs have no ledger entry. This prototype accounts for guest execution intervals, including any host delay during a turn.

A scheduler is a program Space just like the clerk's. Installing it pins one copy of its AArch64 executable and reserves one grant for **all** its decisions on this connection. You can fork the Space to try a different policy. Updating a Space alone has no effect on running code. Call `cadet.scheduler` again to select the new image. The new policy gets fresh local state and a new grant. The clerks keep their registers, remaining credit, inputs and place in the queue.

### Watch a live change

Run this from the repository root after [toolchain setup](README.md#reproduce-on-apple-silicon). It uses an empty collection and leaves your regular Spaces alone.

```sh
./native/build.sh
CADET_ACCEL=hvf ./spaces/repl.sh --fresh native/policy.fnl
```

[The experiment](native/policy.fnl) installs a scheduler that gives clerks 10 ms turns and sends them to the next CPU. While eight clerks are live it installs a second version from a fork. That version gives 15 ms turns and moves in the opposite direction. Both use the same [source](native/choose.c) with different build settings. The test checks each clerk's first and last policy IDs, actual CPU sequence, answer and bill. It then deliberately runs a scheduler that loops forever.

The test prints the path to its SQLite ledger. Use the [timeline command above](#reading-the-bill) with that path and select **Color by scheduler**. The dashed line marks the handoff. A turn already chosen by the old scheduler can finish on the other side of the line. Its next CPU was part of that decision.

### Try the commands yourself

Start `./spaces/repl.sh --fresh` and follow [Eight clerks across CPUs](#eight-clerks-across-cpus) through `(cadet.connect :hvf :native)`. Stop there before creating the workers. The first two commands save the original policy. The next two create a separately editable version. The deposits give each version a different payer.

```fennel
(cadet.new :forward)
(cadet.executable :forward :aarch64 "build/native/forward.elf")
(cadet.fork :forward :reverse)
(cadet.executable :reverse :aarch64 "build/native/reverse.elf")
(cadet.deposit :ops 300 :initial)
(cadet.deposit :backup 300 :initial)
(cadet.scheduler :forward :ops 100)
(cadet.balance :ops)
```

The grant is in milliseconds, from 1 to 250. The balance should show 100,000,000 ns held. For a live switch, enter this complete block together. It creates eight workers and switches policy while the jobs are in flight.

```fennel
(do
  (local group [])
  (for [i 1 8]
    (local worker (.. :worker i))
    (local fork (.. :quote i))
    (local sponsor (.. :account i))
    (cadet.fork :main fork)
    (cadet.put fork :rate (+ 10 i))
    (cadet.bind worker :work fork)
    (cadet.bind worker :program :metered)
    (cadet.deposit sponsor 500 :initial)
    (table.insert group [worker sponsor 250 (.. :job i)]))
  (cadet.spawn-all group)
  (os.execute "sleep 0.055")
  (cadet.scheduler :reverse :backup 100))
```

The pause is on the Mac. The guest keeps running. Timing varies with the host. If the reply shows `live` equal to zero, the switch missed the running jobs. The reply's `epoch` is the new installation's ledger attempt ID. `previous` identifies the old one, `at` is the guest counter at the switch, and `live` counts unfinished clerks sampled there. Compare `at` with each receipt's `started` and `finished` in the same boot. Each entry in `slices` has a `policy` field. Zero identifies the resident dispatcher.

```fennel
(for [i 1 8]
  (local r (cadet.collect (.. :job i)))
  (print r.request r.value r.charge_ns
         (. r.slices 1 :policy) (. r.slices (length r.slices) :policy)))
(cadet.scheduler)
(cadet.schedulers)
(cadet.balance :ops)
(cadet.balance :backup)
```

Calling `cadet.scheduler` without arguments retires the shared pair and settles its active and standby grants. `cadet.schedulers` lists installations newest first, including recovered history after a REPL restart. While an installation is held, the worker has no final call count or debit yet. On retirement it records calls, spent and returned ticks, frequency and the charge in nanoseconds. It rounds up once for the whole grant. Time waiting for work is free. The sponsor's remaining funds stay available for a later explicit installation.

### Give each decision a deadline

**This is preemptive multitasking.** A clerk can keep computing without volunteering to yield. The CPU timer interrupts it, Keel saves its registers, and the dispatcher can run another clerk. A scheduling program can also run too long. For that case the dispatcher needs a decision it can use now. Keel ends the late call and the dispatcher asks the backup to decide again. The old answer can never be applied later.

Three numbers control different things.

| Limit | Example | What happens when it ends |
|---|---|---|
| Clerk turn | 10 ms | Keel saves the clerk so it can resume later if it still has credit. |
| Scheduler decision | 3 ms | Keel stops the service. Cadet discards any late answer and retries the pending choice with the backup. |
| Scheduler grant | 100 ms | The sponsor has paid for all the time it authorized. The scheduler stops even if its current decision has time left. |

The effective timer on each call is the smaller of the decision allowance and the grant left. Reads inside a call do not restart the clock. A successful reply earns a fresh time limit for the next decision, while the balance keeps decreasing. The optional fourth argument to both commands is a whole number of milliseconds from 1 to 250. It defaults to **5 ms**. The limit starts when Keel dispatches the call. Guest timer delivery and host scheduling can add latency. The sponsor's charge for that decision stops at the limit.

Run [the automatic takeover experiment](native/deadline.fnl) in a fresh collection.

```sh
./native/build.sh
CADET_ACCEL=hvf ./spaces/repl.sh --fresh native/deadline.fnl
```

The primary makes 16 decisions, then loops forever on its 17th call. The separately funded standby takes over while eight clerks are live. It changes their migration direction and uses 15 ms turns. The experiment also hangs both policies on the same decision, then disconnects with one final job in flight. Run `./native/check.sh hvf` for the [offline checks](native/reopen-deadline.fnl) that the short grant expired first and both sponsors settled. Use the printed ledger path with the [timeline command](#reading-the-bill). The marker shows the takeover time. A failed call issues no clerk turn.

For an interactive run, open `./spaces/repl.sh --fresh` and enter the following. Both executables come from ordinary program Spaces. The standby is ready before any clerk needs it. The host reserves its grant immediately and bills it only for execution.

```fennel
(cadet.connect :hvf :native)
(cadet.new :late)
(cadet.executable :late :aarch64 "build/native/late.elf")
(cadet.new :reserve)
(cadet.executable :reserve :aarch64 "build/native/reverse.elf")
(cadet.deposit :primary 100 :initial)
(cadet.deposit :backup 100 :initial)
(cadet.scheduler :late :primary 100 3)
(cadet.backup :reserve :backup 100 5)
```

Now create the eight workers and run the group from [the earlier example](#eight-clerks-across-cpus), omitting its second `cadet.connect`. After collecting the jobs, inspect the receipts.

```fennel
(cadet.schedulers)
(cadet.balance :primary)
(cadet.scheduler)
(cadet.balance :backup)
(cadet.schedulers)
```

The first scheduler's `successor` should match the second scheduler's `epoch`. The reverse link is `took_over_from`. The second receipt keeps `backup true` to identify its original role. Its `at` is when it was armed. Its `promoted_at` is when it took over. For failures, `last_ticks / frequency` measures the final call in seconds before the billing cap. A failed decision counts as a call.

Promotion consumes the standby slot. The promoted scheduler keeps its own grant and stays active until it fails or you replace or retire it. Call `cadet.backup` again with a funded program to arm a new standby. Calling `(cadet.backup)` disarms only the waiting standby. Calling `(cadet.scheduler)` retires both and returns to resident dispatch. A standby armed on its own waits for a primary. Replacing one program preserves the other.

### What if a policy fails?

| Event | Result |
|---|---|
| Sponsor cannot cover a new reservation | `unfunded`. The current policy stays installed. |
| Candidate fails the ELF loader | `invalid-elf`. All candidate credit returns and the previous policy stays installed. |
| A decision misses its deadline with credit left | `deadline`. Return remaining credit, promote the standby and retry the pending choice. |
| The grant runs out first or ties the deadline | `exhausted`. The full grant was consumed. Promote the standby. |
| Program faults, returns like a clerk or proposes an invalid turn | `fault`. Charge elapsed ticks, return unused credit and promote the standby. |
| No standby is armed, or it also fails | The resident EL0 dispatcher chooses the pending turn and serves later requests. |
| REPL disconnects | The worker drains admitted jobs, settles both service grants and shuts down the guest. A new guest starts with resident scheduling. |
| Storage worker or guest dies before a durable receipt | The attempt can remain held. The surviving ledger cannot reconstruct an unreported interval. |

Decisions using the same policy instance are serialized. Two stuck policies can delay new turns on their CPUs by both call limits plus timer and dispatch overhead. Already executing clerks retain their own deadlines. There is no automatic withdrawal from another account, automatic restart or guarantee of fairness from arbitrary scheduling code. To resume a paid policy, use another explicit installation, depositing funds first if necessary.

## Disconnect and come back

For this variation, use your regular collection (`./spaces/repl.sh`) in both sessions. Each `--fresh` creates a different collection. In the [single clerk example](#choose-code-data-and-settings), stop just after `spawn` returns `:admitted` for `:invoice`. Enter `(cadet.disconnect)` or exit the REPL with Ctrl-D. The storage worker owns QEMU. It finishes every admitted job, commits each receipt and measured charge to SQLite, then shuts the guest down. Only a REPL holding the collection's journal lock can import the result.

Open the same collection again. You can collect without booting QEMU or reconstructing the worker's bindings.

```fennel
(cadet.jobs)
(cadet.collect :invoice)
(cadet.balance :billing)
(cadet.show :quote)
```

`jobs` lists ledger states. `collect` checks a particular receipt against the fork. The two statuses describe different things.

| What you see | Meaning |
|---|---|
| `unfunded` from spawn | The sponsor could not reserve the full cap. The saved request remains `pending`. Deposit enough credit and retry the identical request. |
| `held` | There is an outstanding reservation. Check again later. If the worker itself died before saving a receipt, the [hold requires investigation](storage/README.md#does-a-retry-cost-another-grant). |
| `ready` or `published` in jobs | SQLite has a paid answer. Collection can finish an interrupted publication. |
| `stored` or `already` from collect | The answer was written to the fork, or the same write was already present. Neither case charges again. |
| `stale` | A used input, program selection or target changed. A deleted answer stays deleted. |
| `full` | Compact the fork, then retry collection with the same ID. |

The default ledger is `sponsors.sqlite` under `(cadet.where)`. To share an existing database with [staged jobs](storage/NATIVE.md), use `(cadet.connect :hvf :native "build/storage/orders.sqlite")`. This selects the database for this session. In a new session, pass the same path to `jobs`, `balance` or `collect`, for example `(cadet.collect :invoice "build/storage/orders.sqlite")`. Keep the collection at the original path for import.

Each live request ID identifies one immutable job in that database. Use a fresh ID for new work. An identical retry before import can retrieve the original receipt. Reusing the ID with changed work is refused. If you lose the ticket, look up its `request` in `cadet.jobs`. Another job on the same fork has its own receipt. Collecting either one still requires its target version to match.

To continue the walkthrough after restarting, reconnect with `(cadet.connect :hvf :native)`. The bindings and original deposit are already saved.

## Restart with two workers

Try this variation in the regular collection after collecting the first quote, while the clerk still multiplies units by rate. Use unused names for the forks. The first fork gives the second worker its own records. The second fork copies the original worker's choices of code, data and optional settings. Change only the second worker's choice of data.

```fennel
(cadet.fork :quote :estimate)
(cadet.put :estimate :rate 8)
(cadet.fork-actor :worker :alternate)
(cadet.bind :alternate :work :estimate)
(cadet.diff (cadet.namespace :alternate))
```

You should see just one changed binding. Both actors point at the same program Space, so a later change to that program will reach both on their next launch. To test different code independently, fork the program too and rebind `program` on one actor.

Press Ctrl-D and run `./spaces/repl.sh` again. First inspect the saved bindings. Then boot the guest and launch each clerk with a new request ID generated by Cadet. The existing `billing` balance must cover each 50 ms reservation at dispatch.

```fennel
(cadet.bindings :worker)
(cadet.bindings :alternate)
(cadet.balance :billing)
(cadet.connect :hvf :native)
(cadet.spawn :worker :billing 50)
(cadet.collect)
(cadet.spawn :alternate :billing 50)
(cadet.collect)
(cadet.get :quote :total)
(cadet.get :estimate :total)
```

The totals should be 42 and 56. The two namespaces survive the restart. Each launch starts a fresh execution. The sponsor is chosen by the caller on each launch. Forking a namespace creates no CPU credit.

## Revoke a running supervisor

A supervisor may need to direct the next clerk to one of two quotes. It has no reason to see the amounts, select a new executable or spend the clerk's credit. The Mac holds the namespace journals. Keel decides whether a particular redirect is within the grant.

The [supervisor](native/router.c) is now a separately linked AArch64 ELF. The native build produces `router.elf` beside `clerk.elf`. With the native guest connected, `worker/work` pointing at `quote`, and both data forks available, install the program, bind it, fund a separate account and delegate one operation.

```fennel
(cadet.router)
(cadet.bind :supervisor :program :router)
(cadet.deposit :ops 1000 :initial)
(cadet.delegate :supervisor :desk :worker [:quote :estimate])
```

The last two arguments to `supervise` are the sponsor and the grant ceiling in milliseconds. The example deliberately spends about 120 ms deciding, so **submit this whole form at once**. The first call returns after the supervisor has entered user mode and proposed the redirect. The next call withdraws the grant while the program is running.

```fennel
(do
  (cadet.supervise :supervisor :desk :estimate :ops 250)
  (cadet.revoke :supervisor :desk)
  (cadet.collect))
(cadet.bindings :worker)
(cadet.balance :ops)
```

Look for `decision="revoked"` and `0 < revoked_at < spent`. Both times are guest counter ticks from launch. Divide by `frequency` to get seconds. `charge_ns` is the actual debit in nanoseconds. Revocation withdraws the authority to redirect. The supervisor can still consume its remaining CPU grant. The worker keeps `quote`.

Give a new grant, allow the redirect to publish, then revoke it. The worker keeps the completed change and stores 56 in `estimate` using its own billing account.

```fennel
(cadet.delegate :supervisor :desk :worker [:quote :estimate])
(cadet.supervise :supervisor :desk :estimate :ops 250)
(cadet.collect)
(cadet.revoke :supervisor :desk)
(cadet.spawn :worker :billing 50)
(cadet.collect)
```

Return the worker to its original destination with `(cadet.bind :worker :work :quote)` before continuing the walkthrough.

| Event | Outcome |
|---|---|
| The sponsor cannot reserve the ceiling | `supervise` returns `unfunded` immediately. No execution starts. |
| A 5 ms grant expires during the 120 ms example | Keel interrupts the supervisor, charges 5 ms and refuses the redirect. |
| The supervisor requests an unlisted destination | Keel returns `denied`. The original binding stands. |
| The supervisor finishes before revocation reaches the guest | A guest decision of `allowed` can still have publication status `revoked` if the grant disappeared before import. |
| Someone edits the selected program or changes or deletes the work binding | The unpublished redirect is stale. Restoring the same name cannot revive the old version. |
| Disconnect before collection | The bridge settles the measured cost. No redirect is published. Start a fresh request after reconnecting. |

### Where the decision happens

1. The [host](spaces/guest.lua) resolves the supervisor's program and architecture like a clerk launch. It stages the ELF and destinations under a fresh request ID. The [SQLite worker](storage/live.inc) reserves the supervisor's grant and dispatches the image. The grant covers guest execution, including the example's delay. It excludes ELF transport and loading.
2. An EL0 loader prepares the image. Keel arms the chosen CPU’s timer. The transport can receive withdrawal on another CPU. A withdrawal and the supervisor's final call compete for one [kernel permit](kernel/delegation.inc). QEMU continues running throughout the decision. The worker settles the debit even when the REPL has yet to call `collect`.
3. The [REPL](spaces/guest.lua) checks the grant, program, environment and worker binding versions under its single-writer lock. Only a current approval can update the namespace. A supervisor receipt records a decision and a charge. It cannot be replayed as a clerk total.

The [boot check](kernel/native-pages.c) verifies the supervisor and clerk have distinct physical code, data and stack pages. They share the virtual ELF layout. The supervisor uses ASID 4. Clerks use even ASIDs from 4 through 18 in a separate exchange. A supervisor gets an opaque redirect handle. Keel refuses clerk data reads in that role. The Mac remains the trusted administrator of program selection, namespaces and grants. The [hosted Fennel callback](spaces/REPL.md#mount-a-namespace-or-delegate-one-change) still runs on the Mac via `cadet.run`.

Run [the test](native/routes.fnl) from a clean collection with `CADET_ACCEL=hvf ./spaces/repl.sh --fresh native/routes.fnl` or substitute `tcg`.

## Replace the program while QEMU stays up

From a second terminal in the same directory, link a clerk that adds a fee of four.

```sh
./native/link.sh build/native/fee.elf native/clerk.c -DFEE=4
```

Back in Fennel, fork the **program** and replace only its AArch64 entry. Keep the same work binding.

```fennel
(cadet.fork :clerk :edited)
(cadet.executable :edited :aarch64 "build/native/fee.elf")
(cadet.bind :worker :program :edited)
(cadet.spawn :worker :billing 50)
(cadet.collect)
(cadet.diff :quote)
(cadet.merge :quote [:total])
(cadet.show :main)
```

Main now has `total=46`. The original clerk is unchanged. Publishing the code is an independent choice. To promote just the executable to the parent program, use `(cadet.merge :edited [:elf-aarch64])`. The recorded result still identifies the program Space used for the calculation. For another quote based on the updated parent, fork `main` again.

## Override architecture like a setting

A program fork can change its own `:arch`. To share a setting across programs, bind a separate configuration Space as `env`. This example gives the laptop its own override of a RISC-V default.

```fennel
(cadet.new :defaults)
(cadet.put :defaults :arch :riscv64)
(cadet.fork :defaults :laptop)
(cadet.put :laptop :arch :aarch64)
(cadet.bind :worker :env :laptop)
(cadet.run :worker :env (fn [s] (s.get :arch)))
(cadet.get :defaults :arch)
(cadet.disconnect)
```

Resolution tries the bound environment's `arch`, the program's `arch`, then the guest's reported architecture. Only the consulted records become dependencies. A fork takes a snapshot, so subsequent changes to defaults do not propagate automatically. An incompatible request fails before dispatch. The guest also checks the actual ELF header. This version runs AArch64 only. Cross-machine placement remains future work.

## What runs where

- **Mac.** The REPL saves bindings in namespace Spaces and stages a snapshot of each launch in SQLite. A [storage worker](storage/live.inc) sends the executable over a private serial connection. The collection keeps immutable files named `.elf-XXXXXX` beside the Space directories. Forks and selective merges share them by reference. Keep these files with the collection when copying it. Old objects are retained.
- **Guest user mode (EL0).** Each CPU runs the same [scheduling loop](native/scheduler.c). The [serial endpoint](native/transport.c) receives requests, translates a destination name into a numbered choice and sends replies. The twenty-three [ELF loaders](native/loader.c) each have write access to one destination.
- **[Keel (EL1)](kernel/README.md).** Keel claims ready work atomically, switches address spaces, records reads of numbered input slots, enforces the timer and checks a conditional choice against the permitted range. Up to four of the twenty-three loaded contexts can execute at once.
- **Runtime.** [The startup stub](native/crt0.c) receives a versioned [startup record](native/actor.h) in `x0` and calls `actor`. [libcadet.a](native/runtime.c) provides `cadet_get`, `cadet_reply` and `cadet_yield` for resumable services. Keel tracks actual input reads on calls through the launch's `work` handle. Returning a signed integer replies to the caller. The current interface supports integer `units` and `rate` and a single `total` result.
- **Time.** Keel meters each clerk and its reads against one grant across all slices. Loading and transport are outside this grant. An invalid image returns `invalid-elf` with zero clerk ticks. Exhaustion or a fault publishes nothing. Both live native dispatch and [staged jobs](storage/NATIVE.md) use the persistent ledger. A machine failure before a receipt is durable can leave a hold. Optional running-turn checkpoints live only in guest RAM.
- **Format.** The [link script](native/actor.ld.S) emits a static little-endian AArch64 ELF64 `ET_EXEC` with exactly two [loadable segments](https://gabi.xinuos.com/elf/07-pheader.html). The loader checks bounds, permissions and the entry point, copies initialized bytes and clears the rest of both windows and the stack. [Fixed mappings](kernel/native-pages.c) give the clerk 32 KiB of executable read-only code, 32 KiB of writable data and a 16 KiB stack. Images can be up to 64 KiB. Use trusted, integer-only actors linked with this runtime. Dynamic libraries, general OS binaries and persistent process state are outside this prototype.

## Repeat the checks

Run `./native/detach.sh hvf` or `./native/detach.sh tcg` to watch a 150 ms clerk finish while its REPL is gone. This test also kills a disposable REPL on purpose. It checks a single charge, rejects a stale answer and verifies that the guest exits.

Run `./native/check.sh hvf` and `./native/check.sh tcg` after the build. [The test](native/check.fnl) links a new actor during one boot, changes bindings and inputs, rejects incompatible images, exhausts a 2 ms grant and reuses the guest. It checks that the boot image is byte-for-byte unchanged. The [parallel check](native/parallel.fnl) also exits with two outstanding grants and [recovers both receipts](native/reopen-pair.fnl) after reboot. [A fresh session](native/reopen.fnl) reopens the compacted Spaces after moving the original ELF files, then runs both saved workers with separate quotes before merging the program and launching it again.

## Why ELF?

| Choice | Trade-off for Cadet |
|---|---|
| [ELF64](https://gabi.xinuos.com/elf/07-pheader.html) | Our cross linker and inspection tools already use it. A small loader can work from loadable segments without a symbol table. |
| [9front a.out](https://raw.githubusercontent.com/9front/9front/front/sys/man/6/a.out) | An appealing compact text/data/bss layout. We'd need an emitting tool or conversion step in this build. |
| [Mach-O](https://developer.apple.com/library/archive/documentation/Performance/Conceptual/CodeFootprint/Articles/MachOOverview.html) | Familiar on the Mac. Its load commands would add a second executable format to the current guest toolchain. |
| Our own binary format | We could minimize header size, at the cost of maintaining a packer, reader and inspection tools. A small Cadet startup record already gives us control over actor semantics. |

ELF describes how to lay out the bytes. Cadet still defines what an actor can ask for, where its messages go and who pays for its CPU time.
