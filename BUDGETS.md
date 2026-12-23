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

The [SQLite ledger](storage/ledger.inc) holds the reservation until settlement. A live network sample can show fewer ticks remaining while the ledger still holds the full grant. Finishing early releases unused credit. A lost receipt can leave a hold requiring [explicit recovery](storage/README.md#does-a-retry-cost-another-grant). For each sponsor, `funded = available + held + spent + forfeited`.

## Where does the chain end?

**No sponsor has an infinite balance.** Even the account called `Root` in the [credit book](budget/credit.ads) holds a finite number of ticks for one grant. [The grant adapter](kernel/fuel.adb) loads it from the allowance the issuer supplied. It is local to that context.

Two things sit outside the accounting.

* **Issuing credit.** A trusted operator can make another deposit with a fresh ID. There is no parent account debited by that operation, capacity check against next second's CPU supply, or authentication of sponsor names in this prototype. The two Macs have independent ledgers. They can issue more credit than they can serve promptly.
* **Keeping the machine usable.** The machine owner pays for boot, interrupt handling between turns, the resident EL0 dispatcher and fallback, the loader, serial service, QEMU, relay, REPL and database. Those have no separate grant today. Work inside a measured interval, including some kernel entry and return time, can still appear on the actor's bill.

| Work with an explicit grant | Who pays |
|---|---|
| Receiving and classifying a packet | The interface sponsor in this test, even for an unbound port |
| Handling a delivered request | The application sponsor |
| Running a clerk or supervisor | The sponsor named at launch |
| Making a decision in a loaded scheduler | Its own sponsor, with a separate deadline for each call |
| Taking over after a missed decision | The standby's sponsor if loaded, otherwise the machine owner |

## Is it worth keeping?

Yes for containing failures and attributing work. A budget alone cannot guarantee a response time, fair service or enough CPU for the next packet. In particular, running out of interface credit can stall every application behind that interface. A sender sees the same silence as it would after packet loss.

Keep the enforcement small. A useful next experiment would measure the unbilled work and give the machine owner a finite, periodically replenished allowance for ordinary service work. Preserve a small independent reserve for wakeup, withdrawal and refueling. A test should exhaust ordinary service credit and still be able to inspect and repair the system. That reserve is a design proposal. The current recovery path runs outside actor grants.
