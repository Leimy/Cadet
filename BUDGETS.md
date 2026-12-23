# Who pays for CPU time?

In the [two-Mac UDP test](net/PAIR.md), the receiving application used its last millisecond halfway through a request. Its reply stopped. The same guest ran a clerk on each of its 36 CPUs, went idle, accepted a new grant and finished the original request. That is why a budget belongs to a piece of work. Emptying one account should leave other work and the means of recovery available.

## Follow one millisecond

On the receiving Mac the test issues these commands against a fresh ledger.

```fennel
(cadet.deposit :web 1 :first)
(cadet.refuel :application :web 1 :first)
(cadet.balance :web)
```

A **sponsor** is the account that pays. A **deposit** adds credit. A **grant** reserves a ceiling for one actor. The deposit ID and grant ID make retries of their respective operations safe. Each operation has its own set of IDs.

| Moment | Available | Held | Spent |
|---|---:|---:|---:|
| Deposit committed | 1,000,000 ns | 0 | 0 |
| Grant reserved | 0 | 1,000,000 ns | 0 |
| Exhaustion settled | 0 | 0 | 1,000,000 ns |

At 24 MHz the [issuer](net/launch.c) receives a grant worth 24,000 counter ticks. [Keel](kernel/dispatch.c) caps a turn at the smaller of the requested quantum and remaining grant. It charges elapsed guest counter time across dispatched intervals. Time asleep between turns costs zero. A migration takes the same remaining grant to the new CPU. A host delay during a running interval can count against the grant, so the bill cannot tell you how many physical CPU cycles the program executed.

The [native SQL profile](sql/README.md#who-pays-for-the-first-lookup) keeps its own ledger inside Keel. The machine owner pays for the ledger and device separately. The prompt starts with the Mac ledger selected.

The [hosted SQLite ledger](storage/ledger.inc) holds the reservation until settlement. A live network sample can show fewer ticks remaining while the ledger still holds the full grant. Finishing early releases unused credit. A lost receipt can leave a hold requiring [explicit recovery](storage/README.md#does-a-retry-cost-another-grant). For each sponsor, `funded = available + held + spent + forfeited`.

## Choose which ledger keeps the account

Build both profiles with `./sql/build.sh`. Start `./spaces/repl.sh --fresh` for a disposable collection. The prompt acts as `:user`. Its `:ledger` slot lives in `:ns_user`.

```fennel
(cadet.bind-ledger :user :host)
(cadet.deposit :compute 100 :first)
(cadet.sql.open :hvf)
(cadet.bind-ledger :user :sql)
(cadet.deposit :compute 80 :first)
(cadet.balance :compute)
(cadet.resolve :user :ledger)
```

The two deposits are independent. The SQL guest now has 80 ms and the Mac has 100 ms. The ledger, sponsor and reference together identify the deposit. Retrying the same amount returns `:duplicate`. Changing it under the same ID returns `:conflict`. Neither retry changes credit.

The selection survives closing the REPL. If you close the SQL guest while it is selected, ordinary deposits fail until you reopen it or explicitly select `:host`. The owner can still use `cadet.sql.deposit` and `cadet.sql.balance` directly or pass an explicit hosted database path to `cadet.deposit` and `cadet.balance`.

## Give a clerk spending rights

Continue above or use another fresh collection. This example makes `worker` the actor and `clerk` its program Space. The owner authorizes up to 20 ms per request from one hosted account.

```fennel
(cadet.bind-ledger :user :host)
(cadet.deposit :compute 100 :first)
(cadet.clerk)
(cadet.put :main :units 7)
(cadet.put :main :rate 6)
(cadet.fork :main :quote)
(cadet.bind :worker :work :quote)
(cadet.bind :worker :program :clerk)
(cadet.grant-ledger :worker :compute [:spend] 20)
(cadet.resolve :worker :ledger)
(cadet.connect :hvf :native)
(cadet.run :worker :ledger (fn [book] (book.spend 20 :invoice)))
(cadet.revoke :worker :ledger)
(cadet.collect :invoice)
(cadet.balance :compute)
(cadet.disconnect)
```

Expect 42. The worker selects an amount and request ID. The grant fixes the payer and permits only this worker's own launch. The owner shorthand `(cadet.spend :worker 20 :invoice)` uses the same authority. Revocation closes admission for subsequent requests. Work already admitted can finish and return its unused credit. **The limit applies to each grant.** A worker can make several requests with fresh IDs. To bound total spending, fund a dedicated account with that amount.

Try the following **before revocation**. Both calls return `false` and an error.

```fennel
(pcall cadet.run :worker :ledger (fn [b] (b.deposit 1 :extra)))
(pcall cadet.run :worker :ledger (fn [b] (b.balance)))
```

The rights are independent. `:balance` allows inspection, `:deposit` allows credit creation and `:spend` allows a metered grant. A deposit-only actor receives a status without the account balance. A ledger callback proposes one operation. Its only inputs are the restricted view and scalar arguments. An error, timeout or second operation discards the proposal.

### Pay for a SQL operation

With the SQL guest open, the owner can give a clerk authority to fund a particular recipient in that guest.

```fennel
(cadet.bind-ledger :user :sql)
(cadet.deposit :compute 80 :first)
(cadet.deposit :storage 100 :first)
(cadet.refuel :driver :storage 100 :io)
(cadet.grant-ledger :client :compute [:spend] 40 :sqlite)
(cadet.spend :client 40 :query)
(cadet.sql.exec "SELECT 6*7")
(cadet.balance :compute)
(cadet.sql.close)
(cadet.bind-ledger :user :host)
```

SQL grants name either the query actor `:sqlite` or its block front end `:driver`. The native clerk profile still draws on the hosted ledger. The two guests cannot transfer grants to one another. Delegation supports the collection's own two ledgers. If a native session uses a custom database, the owner can administer it explicitly but a clerk's existing collection grant cannot follow that switch.

### What enforces the rights?

The [Cadet namespace service](spaces/ledgers.lua) saves each grant in the actor's journal. Switching the prompt's selection leaves existing grants pinned. A namespace fork omits grants, a merge reports `:managed` for a grant, and a revoked slot stays absent across compaction and restart. [Inspect a binding](spaces/REPL.md#what-are-the-real-names) to see its version and destination.

The hosted owner prompt, ordinary Space callbacks and the collection files are trusted. Use the restricted `:ledger` callback for a clerk's proposal. The native ELF receives a metered execution grant. It has no console, account database or deposit syscall. Keel enforces the CPU cutoff. The user-space services handle names, rights, persistence and settlement. Run `./spaces/check-ledgers.sh hvf` or `./spaces/check-ledgers.sh tcg` for the [cross-restart test](spaces/ledgers.fnl).

## Where does the chain end?

**No sponsor has an infinite balance.** Even the account called `Root` in the [credit book](budget/credit.ads) holds a finite number of ticks for one grant. [The grant adapter](kernel/fuel.adb) loads it from the allowance the issuer supplied. It is local to that context.

Two costs still sit outside the accounting.

* **Issuing credit.** A trusted operator can make another deposit with a fresh ID. There is no parent account debited by that operation, capacity check against next second's CPU supply, or authentication of sponsor names in this prototype. The two Macs have independent ledgers. They can issue more credit than they can serve promptly.
* **Keeping the machine usable.** The machine owner covers boot, interrupts between turns, loading, serial framing, the REPL, SQLite, QEMU and the host relay. Work inside a measured interval, including some kernel entry and return time, can still appear on the actor's bill. The native guest now meters two specific parts of the resident services described below.

| Work with an explicit grant | Who pays |
|---|---|
| Receiving and classifying a packet | The interface sponsor in this test, even for an unbound port |
| Handling a delivered request | The application sponsor |
| Running a clerk or supervisor | The sponsor named at launch |
| Making a decision in a loaded scheduler | Its own sponsor, with a separate deadline for each call |
| Taking over after a missed decision | The standby's sponsor if loaded, otherwise the machine owner |

## How does the machine refuel itself?

The native guest has **two finite accounts shared by all its CPUs**. They belong to this boot. The machine owner supplies the following defaults each second, independent of the SQLite sponsors.

| Account | Default credit | What it buys |
|---|---:|---|
| Service | 250 ms | The resident dispatcher's scan that finds eligible work, including the nonblocking interrupt check |
| Recovery | 10 ms | Reading the system account, applying its settings, checking an early refill and routing wakeups |

A ready clerk needs both an opportunity to run and its own sponsor's credit. Its grant stays held while the dispatcher is waiting. A loaded scheduler still pays for its decisions from its own account. The machine never transfers recovery ticks to the clerk or the dispatcher. The reserve pays for the **operation** that can release another service allowance.

**Periodic credit works with tickless sleep.** The [resident EL0 policy](native/allowance.c) keeps a boundary in guest counter ticks. If a visit arrives three periods late, it advances the boundary by three periods and restores each balance to its cap once. Unused credit expires. With no work waiting, no refill interrupt is needed. A CPU with ready work and zero service credit releases its proposals and arms a one-shot wait until that boundary. Several waiting CPUs can each arm a deadline. An early refill wakes eligible queues through Keel's existing notification mechanism. Each dispatcher rescans before claiming anything.

**The measurement has limits.** The resident code checks its own spending at safe points. A scan that starts with one tick of credit may cost more. The bill stops at zero and the excess appears in `overrun_ticks` or `reserve_overrun_ticks`. Empty and denied scans, contention outside the samples, the rest of the built-in policy, and the minimal refusal path are outside these accounts. This relies on trusted resident code. Keel still enforces separate actor and installed scheduler deadlines by preemption. The service account cannot cap total host or guest CPU consumption.

## Try recovery at the REPL

After `./native/build.sh`, start `./spaces/repl.sh --fresh`. Give each of the four network actors enough credit to finish a packet.

```fennel
(cadet.connect :hvf :native 10)
(cadet.deposit :interface 400 :first)
(each [_ actor (ipairs [:nic :ipv4 :udp :application])]
  (cadet.refuel actor :interface 100 actor))
```

Paste this next expression as one unit so the two-second refill deadline does not pass while you type. The first real NIC dispatch uses up the single initial tick. The packet stays in the guest. The serial path returns control to you when a network sample cannot finish.

```fennel
(do
  (cadet.system-budget {:period-ms 2000 :service-us 50000
                        :reserve-us 5000 :initial-ticks 1})
  (local packet (cadet.udp 7001 "one frame"))
  (local stopped (cadet.system-budget))
  (local early (cadet.refuel-system stopped))
  [packet.status stopped.remaining_ticks early.status
   (. (cadet.refuel-system stopped) :status) (cadet.udp)])
```

Expect `["system-blocked" 0 "refueled" "duplicate" "ONE FRAME"]`. The last call collects the pending reply without sending another packet. Use `(cadet.network)` to see one received and one completed frame. Use `(cadet.system-budget)` for the current balances, then `(cadet.disconnect)` to return unused actor credit.

* You can configure the allowance once on a funded, unblocked boot. Choose 10–2,000 ms and positive microsecond amounts whose sum fits the period. Omit `:initial-ticks` for full credit or use 0 to start empty.
* A report's `boot` and `epoch` identify one period. An early refill needs an empty service account. It can restore the cap once in that period. A second request returns `:duplicate`, old reports return `:stale` and a funded account returns `:active` before any refill. The serial operator is trusted. Reading a balance also spends reserve. At `:reserve-empty`, wait until `next_refill` and try again.
* Divide tick counts by `frequency` for seconds. The `spent_ticks` counters are cumulative. `waiting_mask` identifies CPUs waiting for service credit. `timed_waits` counts timed idle waits since boot, including other real deadlines. `quiet_us` is the last interval when **all** CPUs were asleep without an idle timer. A status request wakes the guest.

For an automatic run use `./spaces/repl.sh --fresh native/system.fnl`. The [four-boot test](native/system.fnl) holds eight jobs behind an empty dispatcher, exercises an unattended deadline, consumes the recovery reserve and resumes a blocked packet. Set `CADET_ACCEL=tcg` for emulation and `CADET_CPUS=36` for a larger guest. [Try the same stop between two Macs](net/PAIR.md#exhaust-the-receivers-dispatch-credit).

## Is it worth keeping?

Yes for containing failures and attributing work. A budget alone cannot guarantee a response time, fair service or enough CPU for the next packet. In particular, running out of interface credit can stall every application behind that interface. A sender sees the same silence as it would after packet loss.
