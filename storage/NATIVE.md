# Recover a paid native clerk after a server crash

A native clerk computes `7 × 6` in a four-CPU Keel guest. Kill the SQLite server after it has recorded the answer and charge but before the answer becomes visible in `results`. Close the guest and the REPL. On restart the guest can report **42** without another grant, even when the sponsor has too little remaining credit for a second run.

## Run the crash test

From the Keel directory with the [toolchain](../README.md#reproduce-on-apple-silicon), SQLite, QEMU and `timeout` installed, run

```sh
./storage/build.sh
./storage/check-native.sh hvf
```

Use `tcg` for emulation. The [test](check-native.sh) creates a new database and disposable collection. It deliberately reuses a request ID with changed work to verify rejection. The server kills and messages about signal 9 are expected.

Look for `SETTLED`, `KILL before commit`, then `GUEST quote recovered rev=1 value=42 loads=0 spent=0`. The two printed balances should match exactly. The timing varies. The initial 50 ms deposit is just enough for one 50 ms reservation.

## Where the answer lives

| Step | Durable state | What a restart can do |
|---|---|---|
| Stage | The current SQLite revision contains the ELF, inputs and version information. | The original compiler output and REPL can go away. |
| Reserve | The sponsor's full allowance for this attempt is held. | A second guest cannot launch the same request. |
| Settle | One SQLite transaction saves the receipt and measured charge. It releases unused credit. | A `ready` receipt can finish publication. |
| Publish | A separate transaction checks the revision, inserts the answer and marks the attempt `published`. | A new guest reads the answer and echoes it through its completion actor. |
| Import | The REPL validates the saved versions and appends one record to the original fork. | Repeating the import returns `already` while that record is current. |

The test kills the server **inside the publication transaction**. SQLite rolls back that transaction. The test checks for zero result rows and one paid `ready` receipt before restarting. The guest does no further clerk work. Boot and recovery still take machine time.

An earlier crash can lose the evidence of what ran. If the receipt never committed, the server leaves the full grant `held`. The [ledger guide](README.md#does-a-retry-cost-another-grant) explains manual forfeiture. Faults, exhaustion and forfeiture end that native request. Give a deliberate new attempt a fresh ID. A clerk that exhausts its budget is billed for the grant. A loader rejection consumes zero clerk ticks.

## Run your own job

The [live launcher](../LOADER.md#disconnect-and-come-back) manages its own worker and guest. Here the storage server supplies the job directly to a separately booted guest. You can stage the work before starting QEMU, exit the REPL and reopen it later.

After building, link the example clerk and open the usual collection. These examples assume unused names. For a disposable run use the automated test above.

```sh
./native/link.sh build/native/clerk.elf native/clerk.c
./spaces/repl.sh
```

Create a program and fork in the REPL. The actor's `program` binding selects the ELF. The `work` binding selects the quote to read and later update. An optional `env` binding can select the architecture. This guest requires AArch64.

```fennel
(cadet.new :clerk)
(cadet.executable :clerk :aarch64 "build/native/clerk.elf")
(cadet.fork :main :quote)
(cadet.put :quote :units 7)
(cadet.put :quote :rate 6)
(cadet.bind :worker :program :clerk)
(cadet.bind :worker :work :quote)
(cadet.deposit :billing 50 :initial "build/storage/orders.sqlite")
(cadet.stage :worker :billing 50 :first "build/storage/orders.sqlite")
```

`:initial` identifies a deposit for the sponsor. `:first` identifies a native job for the work Space in this database. Repeating an identical stage request before import is safe. Changing the program, captured inputs, target version, settings, sponsor or cap requires a fresh request ID. A new ID creates a revision and supersedes the previous one. Only the latest revision is served. After a crash use the same database and skip staging.

Start the listener in a terminal. Use a fresh socket path if a killed server left its old path behind.

```sh
build/storage/store serve build/storage/orders.sqlite quote build/storage/quote.sock
```

Boot from another terminal. Running the command a second time reads the committed answer.

```sh
./storage/boot.sh hvf build/storage/quote.sock native
```

Back in the original collection, import the answer. No bindings or connected guest are needed for this step.

```fennel
(cadet.recover :quote :first "build/storage/orders.sqlite")
(cadet.balance :billing "build/storage/orders.sqlite")
(cadet.reads :quote :total)
(cadet.show :quote)
(cadet.diff :quote)
```

`recover` reports `pending` before admission, `held` during an outstanding reservation or `ready` when publication still needs a guest boot. Once published, the first successful import returns `stored` with the answer and original `charge_ns`. A full fork can be compacted before retrying. A changed target, used input, environment selection or executable can make the answer `stale`. An edit to an unread input is harmless. Deleting an imported answer prevents an old receipt from recreating it. A parent merge is still a separate decision.

## Live scheduler receipts

These receipts belong to the configurable clerk and network guest. The [SPARK desktop schedulers](../kernel/initial/README.md#what-happens-when-serial-runs-out) receive independent windows under board authority.

The [live native connection](../LOADER.md#who-pays-for-the-scheduler) reserves scheduler grants in the same ledger as clerks. Each installation creates a private request prefixed with `%` and a fresh attempt. Its manifest pins the collection path, program Space and executable object. The two integer arguments (`units` and `rate` in the shared programs table) store the per-decision limit in milliseconds and the placement for these private requests. The low bit of `rate` is the standby flag. The remaining bits encode zero for shared and CPU number plus one for local. Earlier shared policies are compatible with this encoding. The admission reserves credit before transfer. A failed admission has no attempt. A rejected ELF has a zero-cost receipt.

`policy_runs` records a successful installation's boot ID, guest counter, previous policy and unfinished clerk count. An open attempt holds its full reservation until retirement, fault or timeout. Settlement updates the attempt's charge and the policy's final status and call count in one transaction. A normal retirement uses the existing terminal state `published` in `attempts` and `retired` in `policy_runs`. It publishes no clerk result. The host stores each clerk's `native_slices` and the corresponding `slice_policies` rows together. A missing association means resident scheduling, including receipts from earlier versions.

`policy_stops` records the failed call's raw tick duration, the guest counter when EL0 observed the failure and the successor attempt, if any. It commits with the outgoing charge. A deadline miss with credit left has status `deadline` in `policy_runs` and the generic state `fault` in `attempts`. Reaching the end of the grant produces `exhausted`. The backup has its own hold from installation. It is billed only for calls it actually receives. Promotion does not reserve a second grant. Disarming an unused backup returns the full amount.

For [local scheduling](../LOADER.md#one-scheduler-per-cpu), `policy_decisions` associates each winning decision interval with its clerk attempt and slice number. The settlement transaction checks that the policy belongs to the same boot and, for a local installation, the same CPU. `policy_stop_samples` stores the start tick of a failed decision, which never issues a turn. Together with `policy_stops.last_ticks` it gives the raw failure interval. Older receipts without decision samples remain readable.

For [work stealing](../LOADER.md#work-stealing), the same transaction stores a `native_claims` row per slice. The attempt and sequence identify the winning interval in `native_slices`. The new row adds the original CPU, readiness generation, placement tick and rejected CPU mask. The host checks increasing generations, interval order, a valid mask excluding the winner and reconciliation with Keel's one capped debit. A delayed losing decision may still have consumed scheduler time. Its call counts in `policy_runs` and its policy sponsor's bill, with no extra clerk interval. Pre-existing receipts read back with zero generation, timestamp and misses, and the actual CPU as their source.

For [a revoked running turn](../LOADER.md#recovering-a-running-clerk), `native_fences` stores one row per affected attempt. Its zero-based sequence points at the replacement in `native_slices`. The old generation, CPU, interval, remaining credit and retirement state are evidence only. The worker checks that the generation advances, the replacement starts after the fence on another CPU and the remaining ticks agree with the committed prefix. A single transaction records this evidence, the measured slices and the one sponsor debit. A cold `collect` still validates the original Space versions.

`cadet.schedulers` reads the history for the current collection, including unsettled attempts. Reconnecting starts a new guest with the resident policy. To use a funded policy again, explicitly select it with `cadet.scheduler-on` or `cadet.scheduler`.

## Scope

SQLite and the fork journal have separate commits. The server publishes the answer for its pinned SQLite revision. The REPL decides whether that answer is still valid for the fork. It checks the original collection path, the selected object, the output and formula versions, and the dependencies selected by Keel's actual read mask. Keep the collection at its original path for import. The stable operation ID in the journal survives compaction.

Native and Fennel storage guests share the same sponsor account in one database. A runtime mismatch is refused before reservation. Use the same SQLite file in `cadet.connect` to charge `cadet.spawn` to this account. Direct Fennel `cadet.submit` retains its session grant. This experiment covers local process crashes and guest reboots, with trusted programs and a single journal writer. It does not recover a running CPU frame or undo arbitrary external effects.
