# Who pays for CPU time?

In the [two-Mac UDP test](net/PAIR.md), the receiving application used its last millisecond halfway through a request. Its reply stopped. The same guest ran a clerk on each of its 36 CPUs, went idle, accepted a new grant and finished the original request. That is why a budget belongs to a piece of work. Emptying one account should leave other work and the means of recovery available.

For the Drawterm window, start with [desktop budgets](#who-pays-on-the-live-desktop). For a lost deposit receipt see [how to check the outcome](#did-my-deposit-go-through). The [dispatch and recovery reserve](#how-does-the-machine-refuel-itself) belongs to the clerk and network guest.

## Who pays on the live desktop?

Run `./display/terminal.sh --live --fresh` for a disposable session. Without `--fresh`, the guest keeps your accounts on its [private disk](display/README.md#who-pays-the-bookkeeper) in `.cadet-live/sponsors.raw`. A new collection gets 500 ms once for each of three sponsors. The names are desktop conventions. Keel sees only time in counter ticks.

| What runs | Default allowance | What happens at zero |
|---|---|---|
| Clock and simulation | 50 ms each from `:time` and `:physics` respectively | Only that client stops. Refuel it from an account with available credit. |
| [Optional drawing](display/README.md#reopen-a-saved-clock) in `:desktop-boot` | Up to 50 ms from `:time` after the clock | The guest loads it without credit. Refuel it later. |
| Compositor (`:display`) | 250 ms from `:desktop` | Pictures and guest Station reads stop. Clients retain their grants. [Refuel the display](display/README.md#when-every-picture-freezes). |
| [Guest collection actor](display/README.md#where-does-my-program-live) | Its own 1 ms at boot | The issuer may renew it once by 250 ms per storage request fragment. It cannot spend bookkeeper time. |
| Guest bookkeeper | 1 ms at boot, then a separate machine reserve | At most one 250 ms recovery grant per trusted operation. Inspect with `(c.bookkeeper)`. |
| Each scheduler | Its own 4 ms per 10 ms under board authority | The next window replenishes it. While CPU 0 waits, peers can [steal published work](kernel/initial/README.md#can-work-continue-without-cpu-0). |
| Serial driver and init | Separate 4 ms per 16 ms windows | Serial resumes automatically. New input and pictures can wait. Init spends no time while waiting for its child. |

```fennel
(c.display :simulation)
(c.display :display)
(c.balance :physics)
```

Read `:remaining_us` on an actor in **microseconds** and `:available` on the account in **nanoseconds**. If the simulation alone is exhausted and the account has 50 ms available, use `(c.refuel :simulation :physics 50)`. Amounts for desktop grants are **1–250 whole milliseconds**. The console generates a reference if you omit it. Keep the reference and epoch to retry the same grant. A deposit adds credit to an account. A refuel gives time to an actor.

[Automatic service windows](kernel/initial/README.md#what-happens-when-serial-runs-out) require no deposit. Unused time expires and missed windows do not accumulate. A blocked service can wait for a single deadline. With no work pending there is no periodic refill tick.

## Who pays on the SPARK network guest?

In [Drawterm](display/README.md#send-udp-from-drawterm), the existing scheduler group and serial actor serve both drawing and UDP. Network grants use the same ledger epochs and affine transfer rules as the drawing grants. Keep a unique grant reference per sponsor and epoch across both groups. A live grant in either group keeps compaction busy. The standalone `(c.connect :hvf :network)` session uses its own boot and the same service window sizes. All four network actors start with zero credit. In [the example](net/STACK.md#run-the-stack-on-the-desktop-kernel), `:uplink` pays `:nic`, `:ipv4` and `:udp` even before the guest knows which application wants a packet. `:web` pays `:application`. An interrupt announces work and adds no credit. The desktop guest commits reservations in SQLite. Standalone networking uses the Mac ledger. A clean disconnect returns unused time. `c.system-budget` and `c.refuel-system` apply only to `:native`.

With a [LAN peer](display/README.md#run-against-another-space-station), each guest pays its own actors. A temporary receiver keeps a hosted ledger for one boot. A [resident Station](net/PAIR.md#keep-a-station-running) runs its [own SQLite bookkeeper](sql/README.md#the-resident-station) alongside its Space. The `:interface` sponsor pays 250 ms each for the receiving NIC, IPv4 and UDP actors. `:service` pays 250 ms for the application. An owner refill renews exhausted actors. Neither an attachment nor a packet can authorize a grant. Disconnect leaves the receiver running. Stopping it settles unused time. A crash forfeits unresolved holds once. The bookkeeper's independent recovery grant lets it do this even if every packet actor is out of time.

## Follow one millisecond

In the [two-Mac UDP test](net/PAIR.md), the receiver runs these commands against a fresh ledger after connecting the clerk and network guest.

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

The two deposits are independent. The SQL guest now has 80 ms and the Mac has 100 ms. The ledger, sponsor, generation and reference together identify the deposit. Retrying the same amount returns `:duplicate`. Changing it under the same ID returns `:conflict`. Neither retry changes credit.

The selection survives closing the REPL. If you close the SQL guest while it is selected, ordinary deposits fail until you reopen it or explicitly select `:host`. The owner can still use `cadet.sql.deposit` and `cadet.sql.balance` directly or pass an explicit hosted database path to `cadet.deposit` and `cadet.balance`.

To delegate a **single** allowance, use [an affine guest grant](sql/README.md#one-grant-one-recipient) or [a desktop grant](display/README.md#hand-someone-one-cpu-grant). The recipient can transfer that reservation once or return it unused. The next example gives a worker permission to request new allowances.

## Reuse a deposit name

Your `:ledger` binding selects a persistent Space. Each key names a sponsor. The row shows its balance **in nanoseconds** and the generation in which you can submit a new deposit. The generation belongs to that sponsor. It advances only when the owner compacts the account.

Try this with a fresh account. For the Mac run `./storage/host.sh` and `./spaces/repl.sh --fresh`. For a guest build with `./sql/build.sh`, start a fresh REPL and first enter `(c.sql.open :hvf)` and `(c.bind-ledger :user :sql)`.

```fennel
(c.deposit :demo 100 :friday 1)
(c.get :ledger :demo)
(c.compact :ledger :demo 1)
(c.deposit :demo 40 :friday 2)
(c.deposit :demo 100 :friday 1)
(c.snapshot :ledger :demo)
```

| Request | Result | Total funded |
|---|---|---|
| Add 100 ms using `:friday` in generation 1 | `ok` | 100 ms |
| Compact generation 1 | `compacted`, now generation 2 | 100 ms |
| Add 40 ms using `:friday` in generation 2 | `ok` | 140 ms |
| Original generation 1 request arrives late | `stale`, outcome `committed` | 140 ms |

**A retry carries its original generation.** Keep the same ledger, sponsor, amount, name and generation even if you lost the reply. Within one generation an exact retry returns `duplicate` and a changed amount returns `conflict`. After compaction the retry returns `stale` because the generation is closed. Its `:outcome` reports what happened to the original request. Automatically resending it with the new generation could credit it twice.

**For new credit**, read `(c.ledger-epoch :demo)` once or use the row's `:generation`. Pass that number as the fourth argument to `deposit`. In the reply, `:epoch` is what you sent and `:generation` is the ledger's current value. The original three-argument deposit always means generation 1. This keeps old commands and the automatic desktop deposit safe across reboot. For a grant, omitting the epoch still requests the current one.

`(c.show :ledger)` lists visible account rows. Use `(c.snapshot :ledger :demo)` for a consistent cut of **one** sponsor. The directory has no shared generation across sponsors. A balance grant exposes only its named row. A spend-only grant cannot read the Space. To change credit use the authorized operations. Ordinary `put`, `remove` and `fork` cannot rewrite or copy balances. If an older collection already has a journal named `:ledger`, look for the first free `:cpu-ledger-1`, `:cpu-ledger-2` and so on in `(c.spaces)`.

`(c.compact :ledger :demo 1)` and `(c.compact-ledger :demo 1)` close the same generation. An open local grant returns `busy`. One SQLite transaction folds deposit receipts into an opening balance, summarizes closed local grants and advances the generation. It preserves other sponsors, native clerk jobs and remote loans. Compaction of an ordinary Space leaves the ledger alone. The generation cannot wrap. The [SPARK policy](storage/grants.ads) runs in the hosted worker and the guest ledger actor. Keel continues to meter CPU time.

### Did my deposit go through?

Use `receipt` with the same arguments you gave `deposit`. It checks the selected ledger without adding credit. After the example above, try these lookups.

```fennel
(. (c.receipt :demo 100 :friday 1) :outcome)
(. (c.receipt :demo 100 :tuesday 1) :outcome)
(. (c.receipt :demo 40 :friday 2) :outcome)
```

The answers are `committed`, `not-committed` and `committed`. Both uses of `:friday` are accounted for, even if other deposits or spending have changed the balance. `:status "ok"` means the lookup worked. Read **`:outcome`** for the deposit itself.

| Outcome | What you know |
|---|---|
| `committed` | The exact name and amount were credited in that generation. Record the outcome before acknowledging it. |
| `not-committed` | The generation closed without this name. A delayed request can no longer credit it. If you still want to add credit, issue a new deposit in the current generation. |
| `conflict` | This name was credited for a different amount. Check the original command. |
| `open` | No match yet. A delayed request can still arrive. Retry only the identical request. |
| `future` | The requested generation is ahead of this ledger. Check the binding and generation. |
| `unknown` | The evidence was discarded or an older version compacted this generation. Reconcile separately before creating new credit. |

Keep the original arguments and use the **same ledger** after reconnecting. Check `(c.resolve :user :ledger)` if you have switched bindings. A failed lookup or a closed SQL guest tells you nothing about whether the deposit succeeded.

### When can we reclaim a receipt?

An **acknowledgement** means “I have recorded the outcome and can live without this receipt.” Looking it up does not acknowledge it. The ledger registers the depositing actor before credit can move. Each actor that submits the same request gets its own acknowledgement, even though the account receives the credit just once. A retry from that same actor takes no extra slot.

For the earlier example, ask the ledger which of **your** requests need attention. The count covers all generations of this sponsor. The other fields identify the first pending request.

```fennel
(c.unacked :demo)
(global reply (c.receipt :demo 100 :friday 1))
reply
```

After you have saved the outcome wherever your program needs it, run `(c.ack reply)`. The ledger checks the caller, sponsor, generation, name, amount and exact outcome. It accepts `committed`, `not-committed` or `conflict`. An open request can still arrive, so it cannot be acknowledged as absent. If an acknowledgement reply disappears, check `unacked` again. A repeat returns `duplicate` while the acknowledgement is retained and `missing` once the record is gone.

#### What if Bob goes offline?

Try this with a fresh sponsor. Ada and Bob have permission to deposit into `:shared`. They submit the **same** transaction. Bob loses the reply. Ada records her success and acknowledges it.

```fennel
(c.grant-ledger :ada :shared [:deposit])
(c.grant-ledger :bob :shared [:deposit])
(c.run :ada :ledger (fn [b] (b.deposit 100 :friday 1)))
(c.run :bob :ledger (fn [b] (b.deposit 100 :friday 1)))
(c.run :ada :ledger (fn [b] (b.ack 100 :friday 1)))
(c.compact :ledger :shared 1)
(c.receipt-status :shared 1)
```

The owner sees `:pending 1` and `:depositors 1`. These count registered requests and distinct actors still waiting. Zero counts alone tell you nothing about whether a specific deposit succeeded. Bob's absence keeps the evidence for generation 1 through compaction and reboot. The owner can reuse the name in generation 2 immediately. Other generations can be reclaimed independently. Even the owner gets `busy` from `forget-receipts` while Bob is outstanding.

```fennel
(c.run :bob :ledger (fn [b] (b.unacked)))
(c.run :bob :ledger (fn [b] (b.receipt 100 :friday 1)))
;; Once Bob has recorded the committed outcome
(c.run :bob :ledger (fn [b] (b.ack 100 :friday 1 :committed)))
(c.receipt-status :shared 1)
(c.receipt :shared 100 :friday 1)
(c.balance :shared)
```

Bob's final acknowledgement returns `reclaimed`. The counts are zero. The lookup returns `unknown` and the account still has 100 ms. A delayed deposit stays `stale`. If everyone acknowledges before the generation closes, compaction does the cleanup. The [SQLite adapter](storage/receipt_store.adb) removes the entire generation and its completeness marker together. Dropping individual names early could make a successful deposit look absent.

**Who counts?** The trusted dispatcher supplies the actor's persistent namespace name within the ledger. Sessions using the same actor share one identity. Use separate actors for independent depositors. Only a depositor with the matching grant can acknowledge its own requests. Restore that binding to reconcile after revocation. An ordinary lookup never registers a waiter. If a message could disappear *before reaching the ledger*, call `(c.track-deposit :shared 10 :monday 2)` first and confirm registration before sending it. This adds no credit and preserves even a negative answer. The ledger cannot know about a request it never saw.

**What if Bob never returns?** No timeout declares him reconciled. The [policy](storage/reconciliation.ads) allows 32 registered requests per actor across accounts and 256 per ledger, including acknowledgements awaiting cleanup. At capacity a new request returns `receipt-full` before credit moves. Existing registered requests, lookups and acknowledgements still work. Compaction remains subject to the usual open-grant check. Check each affected sponsor with `unacked`, reconcile the outcomes and close the generation. If all slots are pinned, new deposits must wait. SQLite reuses freed pages within the file. The limits cover receipt tracking, separate from accounts and the rest of the database.

**Upgrading** preserves older named receipts with no recorded depositor. When `receipt-status` reports `:legacy true`, the owner must reconcile those separately before using `(c.forget-receipts :shared 1)` on a closed generation. The newest empty, unregistered cut per sponsor can also answer negative lookups until the next cut.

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

The rights are independent. `:balance` allows inspection, `:deposit` allows credit creation and `:spend` allows a metered grant. A deposit-only actor can check an exact request using `(b.receipt 100 :friday 1)` inside its ledger callback. It receives the outcome without the account balance. Balance-only and spend-only actors cannot look up deposit receipts. A ledger callback proposes one operation. Its only inputs are the restricted view and scalar arguments. An error, timeout or second operation discards the proposal.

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

SQL grants name either the query actor `:sqlite` or its block front end `:driver`. Ordinary native clerk launches draw on the hosted ledger. The guest can also underwrite [one job on another machine](#one-job-on-another-machine). Delegation supports the collection's own two ledgers. If a native session uses a custom database, the owner can administer it explicitly but a clerk's existing collection grant cannot follow that switch.

### What enforces the rights?

The [Cadet namespace service](spaces/ledgers.lua) saves each grant in the actor's journal. Switching the prompt's selection leaves existing grants pinned. A namespace fork omits grants, a merge reports `:managed` for a grant, and a revoked slot stays absent across compaction and restart. [Inspect a binding](spaces/REPL.md#what-are-the-real-names) to see its version and destination.

The hosted owner prompt, ordinary Space callbacks and the collection files are trusted. Use the restricted `:ledger` callback for a clerk's proposal. The native ELF receives a metered execution grant. It has no console, account database or deposit syscall. Keel enforces the CPU cutoff. The user-space services handle names, rights, persistence and settlement. Run `./spaces/check-ledgers.sh hvf` or `./spaces/check-ledgers.sh tcg` for the [cross-restart test](spaces/ledgers.fnl).

## One job on another machine

The SQL guest can reserve up to 250 ms for one specific remote clerk request. The receiving actor sees a spend-only `:ledger` binding. It cannot inspect the payer's balance, create credit or choose another request. The receiver does not deposit any of this time into a local account. The machine owner still supplies the physical CPU, scheduler and transport.

### Try the disconnect

After [toolchain setup](README.md#reproduce-on-apple-silicon), from the Keel directory run the following. Use a trusted Apple Silicon Mac with Python 3 and existing SSH access. `--portable` includes the local QEMU binary and its Homebrew dependencies in the temporary test bundle.

```sh
./sql/build.sh
./spaces/repl.sh --build
python3 -Bu net/lend.py stud1.local --portable --cpus 10 --peer-cpus 36
```

For two guests on one Mac run `python3 -Bu net/lend.py --accel tcg` instead. Both tests use fresh collections. Neither reads your daily Spaces or sends the account database to the other machine.

Add `--pause` to end the process after disconnect. To collect later, repeat the command with `--resume /path/printed/by/the/test` in place of `--pause`. Keep the original host argument. The receiver retains the test collection until confirmation. A resumed test leaves the home directory for inspection. For example, run `build/spaces/cadet /path/printed/by/the/test`, then `(cadet.sql.open :hvf)`, `(cadet.loan :compute :invoice)`, `(cadet.balance :compute)` and `(cadet.sql.close)`. Temporary directories can be purged by the OS. Keep both collections on durable storage for long-lived work.

### Follow the binding

[The test bridge](net/lend.py) runs [the home console](net/lender.fnl) and [the receiving console](net/borrow.fnl). It uses SSH for handoff and reconnect. The [native UDP demo](net/PAIR.md) is separate. The following expressions show which side is authorized to perform each operation. `peer`, `grant` and `receipt` are values exchanged by the bridge.

| Where | Operation | Meaning |
|---|---|---|
| Receiver | `(cadet.endpoint :worker)` | Obtain the stable destination for this actor in this receiver's native ledger. Recreating the database yields another address. |
| Home | `(cadet.sql.open :hvf)`, `(cadet.bind-ledger :user :sql)` and `(cadet.deposit :compute 100 :first)` | Create 100 ms of credit in the private guest account database. |
| Home | `(cadet.lend :compute 20 :invoice peer :worker)` | Reserve 20 ms. The same payer and reference return the original ticket on retry. A different destination, actor or amount conflicts. |
| Receiver | `(cadet.accept grant)` and `(cadet.resolve :worker :ledger)` | The trusted receiver owner installs and inspects the binding. The worker already has a program and a work fork. Forking the namespace omits the grant. |
| Receiver | `(cadet.connect :hvf :native)` and `(cadet.run :worker :ledger (fn [book] (book.spend 20 :invoice)))` | Submit the one allowed request. The local native worker records the ticket and immutable inputs. Keel enforces the tick limit. |
| Receiver | `(cadet.collect grant.ticket)` | Save the answer on the receiver's fork. A new console can collect by **ticket** from the stored execution receipt even after revocation. |
| Home | `(cadet.loan :compute :invoice)` and `(cadet.settle receipt)` | Check the hold and settle the matching receipt. The home ledger computes the charge itself using the reported tick frequency, rounds up to whole ns once and releases the remainder in the same transaction. |

### Where can we stop safely?

| Interruption | Durable result |
|---|---|
| Home committed the reservation but has no terminal receipt | 80 ms available, 20 ms held, zero spent. A timeout cannot release the hold. |
| Receiver committed the result, connection ended before delivery | Reconnect and fetch that ticket. Only the stored receipt is needed. The receiver can be offline until then. |
| Home committed settlement but confirmation was lost | Inspect `loan`. An identical receipt returns `:duplicate`. A conflicting receipt is refused. |
| Receiver was lost permanently, or died without a terminal receipt | The hold remains unresolved. The demo cannot prove non-execution and offers no automatic refund or second execution. |

The test closes the first SSH session deliberately after a commit marker, before the receipt is sent. It opens a fresh session, revokes the binding, collects the saved answer and settles on a rebooted home guest. A second reboot checks duplicate settlement. It verifies one native execution, zero receiver deposits, one home charge and no remaining hold. Only a receipt and the sample value cross back. Merging a remote data Space is a separate operation.

**Trust boundary.** Use paired owner consoles you control. SSH authenticates the channel. The ticket identifies the grant. The guest verifies the tuple and tick arithmetic, and relies on the receiver for honest measurements. The receiver relies on its owner to install only genuine grants. These checks do not attest remote execution or prevent a dishonest owner from cloning a database. Neither Keel kernel knows about remote accounts.

## Where does the chain end?

**No sponsor has an infinite balance.** Even the account called `Root` in the [credit book](budget/credit.ads) holds a finite number of ticks for one grant. [The grant adapter](kernel/fuel.adb) loads it from the allowance the issuer supplied. It is local to that context.

Two responsibilities remain with the machine owner.

* **Issuing credit.** A trusted operator can make another deposit with a fresh ID. There is no parent account debited by that operation, capacity check against next second's CPU supply, or authentication of sponsor names in this prototype. The two Macs have independent ledgers. They can issue more credit than they can serve promptly.
* **Keeping the machine usable.** Boot, host tools and kernel work between turns sit outside actor grants. Work inside a measured interval can include some entry and return time. Desktop services have separate windows. The [SQL guest](sql/README.md#who-pays-for-the-first-lookup) gives the bookkeeper and block hub 250 ms each per boot. The clerk and network profile meters two parts of its resident services as described below.

| Work with an explicit grant | Who pays |
|---|---|
| Receiving and classifying a packet | The interface sponsor in this test, even for an unbound port |
| Handling a delivered request | The application sponsor |
| Running a clerk or supervisor | The sponsor named at launch |
| Making a decision in a loaded scheduler | Its own sponsor, with a separate deadline for each call |
| Taking over after a missed decision | The standby's sponsor if loaded, otherwise the machine owner |

## How does the machine refuel itself?

The **clerk and network guest** opened with `(c.connect :hvf :native)` has two finite dispatch accounts shared by all its CPUs. The commands `c.system-budget` and `c.refuel-system` control these accounts only. They belong to this boot. The machine owner supplies the following defaults each second, independent of the SQLite sponsors.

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
