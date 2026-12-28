# Sell widgets while the laptop is offline

Imagine a Station with 100 widgets and two counters. If both counters fork a value of 100, both could promise the last widget. Discovering the conflict at merge time would be too late for the customers.

**Give the laptop the right to sell 40.** The Station can still sell 60. Each side can commit a sale locally because the two amounts already fit within the stock. This is called escrow.

## Follow one order through the crashes

From a [source checkout](../README.md#reproduce-on-apple-silicon) with QEMU, run the whole trip on private local guests.

```sh
./warehouse/build.sh
./fnl warehouse/check-orders.fnl
```

The [test](check-orders.fnl) reserves 40 widgets, loses the reply and reboots. It retries the grant, disconnects, sells 35 and kills the laptop guest before the clerk sees the receipt. After another offline boot, the same order is a duplicate. Six more would exceed the grant. Sealing freezes the sale list through another crash.

On reconnect the Station writes inventory and creates a [Linda pick ticket](../linda/README.md) in **one guest SQLite transaction**. The first crash forces out dirty inventory pages before the ticket insert. Recovery finds the original 40 held, zero sold and no ticket. The next five crashes happen after commit and before reply. Each time the client also dies and the next attempt reads the same Space from disk.

| Station revision | What survived |
|---|---|
| 1 | 35 sold, 65 free, one ready ticket named `:order-1-1` |
| 2 | Sol holds the ticket. A second reservation finds no work. |
| 3 | A supervisor transferred the ticket to Nia. Sol's delayed result is stale. |
| 4 | Nia packed 35 in four cartons. A result for 34 was refused. |
| 5 | The simulated carrier accepted the shipment. Both senders recover tracking number 5. |

The order's identity is **Station Space ID, grant generation, sale number**. Neither a new worker nor a reboot changes it. A retry with two sales of 20 and 15 conflicts even though their sum is right. The test then opens a separate grant, reuses sale number 1 and checks that sales of four and six become two distinct tickets. An old settlement cannot recreate the first ticket.

From a connected Fennel worker, the successful steps after settlement look like this. The warehouse example uses the east depot and ten widgets per carton.

```fennel
(global s ((. (require :linda.tuples) :open) c :shared))
(global held (s.reserve [:pick :east s.int] :nia))
(global qty (. held.tuple 3))
(global done (s.finish held [:packed :east qty (math.ceil (/ qty 10))]))
(s.ship done)
(s.manifest)
```

Use `s.inspect` and `s.handoff` for recovery. The harness drives those decisions explicitly. A real carrier would need to honor the same durable order ID at pickup. Here the manifest entry **is** the dispatch.

## Try the crash

From the repository root, prepare the [Apple silicon build tools](../README.md#reproduce-on-apple-silicon), including QEMU. This is a source experiment with disposable Keel guests. Preview 4 does not include it.

```sh
./warehouse/build.sh
./fnl warehouse/check.fnl
```

The default uses local four-CPU guests. Add `--accel tcg` for emulation. To put the Station on a second Apple silicon Mac with key-based SSH access, substitute its hostname and select supported CPU counts.

```sh
./fnl warehouse/check.fnl stud1.local --portable --cpus 10 --peer-cpus 36
```

SSH sets up a private test directory, starts the guest and manages the connection. Inventory messages travel over the [guest UDP path](../net/PAIR.md). The test uses its own disks on both Macs and removes them when finished. The regular Station can stay running. Offline boots have no Station connection.

| What the test does | What the next request establishes |
|---|---|
| Drop the first reply granting 40 | The Station holds 40. The laptop cannot sell until a retry after reboot confirms the same grant. |
| Sell 35 offline, kill the guest after SQLite commits and discard the reply before the clerk sees it | A second checkout cannot sell 61. The laptop reboots offline with 35 sold. Repeating order 1 gives the same receipt. Changing its quantity conflicts. |
| Try to sell six more | Only five remain. The laptop seals the grant, so even a sale of one now fails. |
| Reconnect, report 35 and lose the UDP reply | After both guests reboot, the Station remembers 35 sold. Retrying the sealed report returns a duplicate receipt. Five unused rights are back at the Station. |
| Compact the wallet, reboot and deliver old messages | The original grant cannot reopen. A request for 66 fails. A new grant for 65 succeeds and is returned unused. Final balance is **35 sold, 65 free**. |

A message such as `missing resident receipt` during the deliberate kill comes from the guest shutdown check. The test requires the guest to exit abnormally at that point. It then checks the recovered sale on disk.

## Read the Fennel

In [check.fnl](check.fnl), `d` is a running desktop connection and `sid` identifies the remote Space. This is the happy path inside the harness. Reopen the same wallet with the new connection after each reboot.

```fennel
(local inv (require :warehouse.inventory))
(local sid (inv.identity d))
(local w (inv.open d sid))
(w.allocate 1 40)      ; grant generation 1, quantity 40
(local sell (w.clerk 1))
(sell 1 35)            ; order 1, quantity 35, works offline
(w.balance)            ; 40 granted, 35 sold
(w.seal 1)             ; stop accepting sales, freeze the count
(w.settle 1)           ; online again, report 35 and return the other five
```

The [Fennel owner](inventory.fnl) retains the management operations. A clerk only needs the sale function for its generation. Orders start at 1 and advance by one. Retry an uncertain order with the same number and quantity before issuing another. Each wallet retains the ordered quantities until settlement, returns a receipt for its latest sale and rejects older orders. After settlement it keeps the holder and the last generation, so late grants and orders cannot restore stock. A new generation may start again at order 1.

## Where the guarantee ends

The Station and laptop each own a private [SQLite row](row.inc) scoped to the Station Space. A fork of an ordinary Space cannot copy the right to sell. [SPARK](escrow.adb) checks each transition in the existing guest storage actors. Their user-mode C adapters handle wire formats and SQLite. The [build](build.sh) compares the shared kernel and startup image byte for byte with the ordinary desktop.

This version supports one lot, one trusted warehouse and one outstanding grant. The owner forwards only a confirmed grant and the actual sealed list of up to 100 positive sales. The disposable warehouse row format changed to hold these quantities. Older experimental disks are rejected. Only sales from a sealed laptop grant create pick tickets. The competing counter in the stock test just consumes local stock. The Fennel closure is a programming interface. Anyone with full owner access is trusted. A holder ID alone cannot authenticate a statement. Cloning or rolling back a wallet disk could spend the same rights twice. The test covers a guest process crash, not loss of the host disk or atomic delivery of physical goods.

**An unreachable laptop keeps its allocation.** Silence cannot tell the Station whether the laptop has sold zero or all 40. Returning that stock on a timer could oversell it. [Verification and counterexamples](../VERIFICATION.md#offline-warehouse) cover this tradeoff.
