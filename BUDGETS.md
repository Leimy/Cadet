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

The [native SQL profile](sql/README.md#who-pays-for-the-first-lookup) keeps its own ledger inside Keel. Use `cadet.sql.deposit` and `cadet.sql.balance` for that volume. The machine owner pays for the ledger and device separately. Other profiles use `cadet.deposit` and `cadet.balance` on the Mac.

The [hosted SQLite ledger](storage/ledger.inc) holds the reservation until settlement. A live network sample can show fewer ticks remaining while the ledger still holds the full grant. Finishing early releases unused credit. A lost receipt can leave a hold requiring [explicit recovery](storage/README.md#does-a-retry-cost-another-grant). For each sponsor, `funded = available + held + spent + forfeited`.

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
