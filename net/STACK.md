# Native networking on Keel

Send a message to the guest and watch four independent AArch64 programs handle it. Each is an **actor** with its own address space and CPU grant. Only one needs to know how a VirtIO network card works. An application can offer a service without knowing the machine's Ethernet address, choosing a source port or touching a device register.

To have a second guest originate the request, see [Send UDP between two Keel guests](PAIR.md). The walkthrough below uses the Mac as the Ethernet peer.

## Transport status

The reference board and the [native Mac app](../mac/README.md#talk-to-a-station) both run the four UDP actors. A separate [SPARK HTTP experiment](web/README.md) loads a passive TCP endpoint, a VirtIO NIC driver, an IPv4 actor and an HTTP actor backed by a guest Space and a separate VirtIO block driver. A seventh actor hosts the Fennel REPL. The headless Apple guest can fork the prompt's `:repl` Space, publish from a saved function and recover both the selected environment and the website from disk. Connection state, flow control, retransmission timers and CPU accounting belong in user-space actors. On the Mac, vsock carries console traffic and an optional VirtIO NIC carries Ethernet frames to the resident Station. The older [hosted TCP bridge](../spaces/README.md) runs its TCP endpoint on the Mac.

## Run the stack on the desktop kernel

**Already in Drawterm?** [Fund the actors and send UDP](../display/README.md#send-udp-from-drawterm) at that prompt. Choose the local test peer or [a second Keel Station on the LAN](../display/README.md#run-against-another-space-station). Drawing and networking share one boot of the [single initial actor kernel](../kernel/initial/README.md#how-does-a-device-reach-an-actor).

For a headless session, use `:network` in the plain REPL. Headless networking uses `build/display/live.img` and receives its ELFs on the console. Drawterm uses `build/display/desktop.img`, the same kernel plus storage services for [booting from Spaces](../display/README.md#reopen-a-saved-clock). In Drawterm the guest originates requests to a private Mac peer. In the following server example the Mac originates requests to the guest. Both return the peer's reply to Fennel.

From `keel-spark`, after [toolchain setup](../README.md#reproduce-on-apple-silicon), run

```sh
./net/initial/build.sh
./spaces/repl.sh --fresh
```

At the Fennel prompt, use `:tcg` for emulation or `:hvf` on Apple Silicon. Omit the count to use [the launch default](../README.md#choose-a-cpu-count). The Mac hosts the prompt, ledger and private Ethernet peer.

```fennel
(c.connect :hvf :network 10)
(c.actors)
(c.deposit :uplink 240 :start)
(each [_ actor (ipairs [:nic :ipv4 :udp])]
  (c.refuel actor :uplink 80 actor))
(c.deposit :web 60 :start)
(c.refuel :application :web 60 :service)
(c.udp 7001 "Hello, Keel!")
(c.network)
(c.disconnect)
(c.balance :web)
```

Expect `"HELLO, KEEL!"`. Port 7000 echoes bytes unchanged. Each actor starts with zero CPU time. The first sponsor funds three separate 80 ms grants and the second funds the application for 60 ms. Disconnect settles the four reservations. Look for zero `:held` on the account.

* `(c.network)` reports `:kernel "initial"`, `:nic_irqs`, `:received`, `:frames` and the remaining grants. An interrupt can cover several completions.
* `:worker_turns` counts completed turns by CPU. Index 1 is CPU 0, which handles admission, notifications and serial commands. The other schedulers claim the four actors from the [shared queues](../display/initial/work_queues.ads).
* `:serial_turns`, `:serial_cutoffs` and `:serial_resumes` track the serial actor. The schedulers and serial driver have [independent windows](../BUDGETS.md#who-pays-on-the-spark-network-guest). With no work, CPUs can sleep until an interrupt.

If a grant runs out during a request, refuel that actor using a fresh grant reference. Call `(c.udp)` with no arguments to collect a pending reply. A disconnect discards pending packet state. The [two-guest test](PAIR.md) also compares a delayed response with a lost datagram.

```sh
./fnl net/initial/check.fnl tcg --cpus 4
./fnl net/duet.fnl --initial --cpus 10 --peer-cpus 4 --drop
```

The [headless server check](initial/check.fnl) sends an Ethernet frame **without sending any serial commands** until the reply arrives. Under TCG it checks for a quiet exception trace before and after the packet. It also exhausts each grant, renews it and reopens the ledger to check settlement. For clerks, replaceable scheduling policies and the shared dispatch allowance, use the following mixed profile.

## Use the REPL and the NIC together

The [clerk and network guest](../LOADER.md) starts four network actors before accepting clerk jobs. The Mac worker keeps its serial connection and a private Ethernet link open until disconnect. The guest decides when its CPUs can sleep. This mixed profile retains the [older privileged dispatcher](../kernel/dispatch.c).

Build once with `./native/build.sh` or `./net/stack-build.sh`. Both produce the same image. `build/native/guest.img` points to `build/net/stack.img`. Run `./spaces/repl.sh --fresh` for an empty collection. The Fennel evaluator, Space journals and SQLite worker run on the Mac. This command boots **one** native VM and loads the network actors as separate ELF programs.

```fennel
(cadet.connect :hvf :native)
```

The guest defaults to [four virtual CPUs](../README.md#choose-a-cpu-count). Set `CADET_CPUS=10` for the REPL, `build/net/peer` stack tests and benchmarks. For an explicit per-guest override use `(cadet.connect :hvf :native 10)` in place of that call. Any count from 4 through 36 works with the same image. The count is fixed for that boot. [Try two different sizes over UDP](PAIR.md).

All four actors start suspended. A **deposit** adds CPU time to a sponsor’s persistent account. A **grant** reserves some of that time for exactly one actor on this boot. The last argument names the operation so a retry is safe. Here the owner of the interface pays for three actors, and the application owner pays for the fourth. You can pick a different sponsor for each one. See [who pays for the rest](../BUDGETS.md).

```fennel
(cadet.deposit :uplink 240 :start)
(cadet.deposit :web 60 :start)
(cadet.refuel :nic :uplink 80 :driver)
(cadet.refuel :ipv4 :uplink 80 :ip)
(cadet.refuel :udp :uplink 80 :transport)
(cadet.refuel :application :web 60 :service)
(cadet.network)
```

Pause for a moment, then read the counters again. The serial command itself wakes the guest. `quiet_us` measures how long **all online CPUs** had been in untimed waits when the first byte arrived. `timed_waits` counts idle alarms armed since boot. It should stay zero here. The per-actor balances in `remaining_ticks` should be unchanged.

```fennel
(cadet.network)
(cadet.udp 7000 "Hello, Keel!")
(cadet.udp 7001 "Hello, Keel!")
(cadet.network)
```

Expect `"Hello, Keel!"` and `"HELLO, KEEL!"`. The worker sends each message as an Ethernet frame to the guest NIC. After each send it requests a serial balance sample so it can tell you if the packet needs more CPU time. It returns the bytes from the reply after checking the addresses, lengths and checksums. The two calls raise both `received` and `frames` by two. The driver increments `received` on accepting a frame, and `frames` when it retires one. `nic_irqs` also includes transmit completions. Several completions may share an interrupt.

Now use that same connection for a clerk. The program binding selects the executable. The work binding points its inputs and output at a private fork. Deposit 100 ms into the clerk sponsor’s SQLite account and reserve up to 50 ms for this run.

```fennel
(cadet.clerk)
(cadet.put :main :units 7)
(cadet.put :main :rate 6)
(cadet.fork :main :quote)
(cadet.bind :worker :program :clerk)
(cadet.bind :worker :work :quote)
(cadet.deposit :billing 100 :initial)
(cadet.spawn :worker :billing 50 :invoice)
(cadet.udp 7001 "same guest")
(cadet.collect :invoice)
(cadet.show :quote)
(cadet.network)
(cadet.disconnect)
```

Look for `"SAME GUEST"` and `:total 42`. Compare `boot` on the receipt and the status samples. They identify one worker session and its single QEMU process. The clerk may finish while you type. For a measured overlap, run `./spaces/repl.sh --fresh net/repl.fnl` from the shell. The [test](repl.fnl) brackets a UDP request with two guest timestamps during a long job, repeats with eight migrating clerks and checks that a scheduler installed for clerk work receives no calls for packets alone.

**Limits.** The wire is private to this session. Supported ports are 7000 and 7001, with 0–1,472 payload bytes. A supervisor operation owns the REPL connection until collected. A clean disconnect returns unused credit before it replies when no clerk is running. With a clerk still running, the worker finishes admitted work and settles the grants in the background. A pending UDP reply belongs to this connection and is discarded on disconnect. A new connection starts a new VM. The separate Lua bytecode experiment selected by omitting `:native` retains its own image.

If service credit runs out before an actor parks, a status request can instead return `:system-blocked`. Check `(cadet.system-budget)`. You can [restore the shared dispatch allowance](../BUDGETS.md#try-recovery-at-the-repl) without adding funds to any actor. Use `(cadet.udp)` to collect a pending reply.

## Run out of credit and resume a packet

Start a **fresh** REPL with `./spaces/repl.sh --fresh`. For the SPARK guest, replace `:native` in the first line with `:network`. Give the application just 1 ms. The loop sends full-sized messages until the first grant runs out. Each request actually goes through VirtIO. The number of replies varies with the machine.

```fennel
(cadet.connect :hvf :native)
(cadet.deposit :uplink 600 :start)
(each [_ actor (ipairs [:nic :ipv4 :udp])]
  (cadet.refuel actor :uplink 200 actor))
(cadet.deposit :web 1 :start)
(cadet.refuel :application :web 1 :small)
(do
  (var stopped nil)
  (for [i 1 5000 1 &until stopped]
    (local r (cadet.udp 7001 (string.rep "a" 1472)))
    (when (= (type r) :table) (set stopped r)))
  stopped)
(cadet.balance :web)
(cadet.network)
```

Look for `{:actor "application" :status "exhausted" ...}` and 1,000,000 ns spent by `web`. A grant in use appears in `held` until exhaustion or retirement. In the meantime `(cadet.network)` shows the live usage under `actors`, measured in guest ticks. The saved registers, private memory, partially processed packet and notification latch stay with the guest. Idle CPUs can sleep while you decide what to do. On `:native`, clerks can run too.

Deposit again, then give the application a **new** grant. Compare the boot ID and PID before and after.

```fennel
(cadet.deposit :web 20 :extra)
(cadet.refuel :application :web 20 :second)
(let [reply (cadet.udp)] (when reply (length reply)))
(cadet.udp 7001 "we're back")
(cadet.network)
(cadet.disconnect)
(cadet.balance :web)
```

If `pending` was true, the no-argument call collects the original 1,472-byte reply without transmitting a second packet. If it was false, the worker stopped before sending the next frame, so there is no outstanding reply and `(cadet.udp)` returns `nil`. The next request should return `"WE'RE BACK"`. A new send cannot displace a pending request. If a second actor exhausts its own grant while finishing the packet, the result names that actor. Fund it and collect again.

`(cadet.refuel actor sponsor ms ref)` accepts 1–250 whole milliseconds within the guest timer limit. A live grant cannot be replaced. Once it runs out you can choose a different sponsor. The [ledger](../storage/README.md#network-grants) never transfers funds automatically.

| Status | What happened |
|---|---|
| `funded` | A fresh hold was committed and the actor was offered a turn. Check `current` for its state after running. |
| `unfunded` | There was insufficient available credit. You can deposit and retry the same request. |
| `active` | The actor still has credit. Its existing grant remains in place. |
| `duplicate` | The sponsor already issued this grant ID. The old attempt number is returned, even across boots. |
| `conflict` | This sponsor used the ID for a different actor or amount. |

Run `CADET_NET_PROFILE=network ./spaces/repl.sh --fresh net/refuel.fnl` to test the SPARK guest. On `:native`, run `./spaces/repl.sh --fresh net/refuel.fnl` to [exercise all four actors](refuel.fnl), compare individual bills and run a clerk while the network is suspended.

## Send a message

From `cadet/keel-spark`, use the [native toolchain](../README.md#reproduce-on-apple-silicon) and QEMU with the Arm virt machine, SMMUv3 and VirtIO PCI. Run `./tools.sh` once if you have no `KEEL_TOOLS` cache. After building, you can run the peer directly.

```sh
./net/stack-build.sh
build/net/peer hvf udp 7001 "Hello, Keel!"
build/net/peer hvf udp 7000 "Hi Keel!"
```

Look for these lines among the receipts.

```text
UDP 192.0.2.2:7001 replied (12 bytes) HELLO, KEEL!
UDP 192.0.2.2:7000 replied (8 bytes) Hi Keel!
```

Use `tcg` in place of `hvf` for software emulation. Each command starts a fresh VM, loads the four ELFs, asks for the guest's Ethernet address with ARP, exchanges a datagram and shuts down. The maximum message is 1,472 bytes.

The [Mac peer](peer.c) at `192.0.2.1` and the guest at `192.0.2.2` share a **private Ethernet link** over a local socket pair. The addresses exist only there. No Mac interface or route is installed. Use the peer to reach the guest. A separate serial connection carries executables, readiness, shutdown and receipts. All test packets and replies travel through the virtual NIC.

## Who pays for an unsolicited packet?

**The interface owner pays to find out where a packet belongs.** A sender cannot select a payer by putting a port number in a packet. In the REPL you name the sponsor of each actor before it runs. For repeatable measurements the **standalone test peer** still uses [fixed allowances](stack.h) outside SQLite. Its [launcher](launch.c) gives the NIC, IPv4 and UDP actors 80 ms each from a 240 ms interface allocation and the application 60 ms.

Try it on a quiet wire.

```sh
build/net/peer hvf sleep
```

The peer reads the parked balances after 350 ms and lets the guest go quiet again before sending a correctly checksummed UDP datagram to an unbound port. Next it asks for the guest’s Ethernet address and sends a request to the uppercase service. This is [one HVF run](../build/net/hvf/sleep-1.log). Times and interrupt counts vary.

| Interval | NIC interrupts | Interface ticks | Application ticks |
|---|---:|---:|---:|
| Quiet for 352.6 ms | 0 | 0 | 0 |
| Unbound port 9999 | 1 | 2,071 | 0 |
| ARP | 1 | 5,691 | 0 |
| Bound port 7001 | 2 | 6,249 | 696 |
| Quiet again | 0 | 0 | 0 |

The interface pays for the return path too. The application pays when its own code runs, including processing any request that UDP accepts on a bound port. A stranger who knows a bound port can cause that work. This test has no per-client admission or rate control. The standalone peer uses one-shot grants. In the REPL, exhaustion suspends the actor until you explicitly refuel it.

For each row the peer asks the issuer for parked balances after the driver has retired the expected frames. The final totals also include startup and shutdown. The idle check compares individual grant balances in ticks, so rounding to milliseconds cannot hide a debit. The peer controls the traffic between samples. These observations are separate reads of quiescent actors, with no global snapshot guarantee during concurrent arrivals.

## Follow one request

```text
Mac peer  ⇄  QEMU virtio-net-pci
                       ⇅  device queues and packet buffers
                 NIC driver       (address space 20)
                       ⇅  Ethernet frame
                 IPv4 actor       (address space 22)
                       ⇅  addresses and UDP datagram up, UDP reply down
                 UDP actor        (address space 24)
                       ⇅  local operation and payload up, payload down
                 application      (address space 26)
```

1. The [driver](nic.c) negotiates the device and posts four receive buffers. The card writes a frame into one of them. An interrupt wakes the driver, which copies the frame into a message for the IPv4 actor.
2. The [IPv4 actor](ipv4.c) [validates the headers](ethernet.h), answers ARP and ICMP Echo itself, and passes UDP traffic up without Ethernet padding. It remembers where to send the reply.
3. The [UDP actor](udp.c) calls the same [SPARK receive check](datagrams.adb) as the [client](client-udp.c) for lengths, source port and checksum. It selects `ECHO` on port 7000 and `UPPER` on 7001. The [resident Station](PAIR.md#persistent-station-space) also handles checked Space messages on port 7002. The [application](service.c) receives just that operation and the data. It returns the bytes unchanged or converts ASCII lowercase to uppercase.
4. UDP builds a checksummed reply. IPv4 adds the return addresses and Ethernet envelope. The driver transmits it and waits for completion before recycling the buffer.

To change the application, edit [service.c](service.c) and run `./native/link.sh build/net/initial/service.elf net/service.c` for `:network` or `./native/link.sh build/net/stack/service.elf net/service.c` for `:native`. The next boot loads that file. The peer checks the expected answer, so change its [expectation](stack-peer.inc) too if you change the protocol.

## Where Keel stops

On `:network`, the [first actor](initial/network_start.adb) configures the board in user mode. The [service constructor](initial/network.adb) loads the programs and requests the [device grant](../kernel/initial/README.md#how-does-a-device-reach-an-actor) for the NIC. Both profiles [link the same user programs](link-actors.sh).

On `:native`, the [mixed image](stack-build.sh) enables [generic notifications](../kernel/notify.inc) in Keel's dispatcher and uses the ordinary timer and credit book. [Board setup](platform.c) runs once at boot. It assigns the NIC registers and eight pinned DMA pages to the driver. The SMMU limits the device to those eight pages. The [user-space launcher](launch.c) assigns the four slots in a fixed order and loads one ELF per slot through the [native loader](../native/loader.c). Only the network driver receives that device grant. The REPL can load clerks only in the eight separate clerk slots.

Adjacent actors share a [pair of message pages](channel.h). Each page has one writer and a read-only receiver. The writer fills a cell before publishing its sequence number. The reader copies it into private memory. The driver can have two frames outstanding. Even a discarded frame gets a local acknowledgement so its cell can be used again. A notification wakes the neighbor after publication. The bytes stay in user space. The [single-CPU experiment](README.md#follow-one-packet) separately explores lending a packet page in place.

## How the actors sleep

On `:network`, CPU 0 observes the latched interrupt and signals the NIC from user mode. The [per-CPU schedulers](../display/initial/services.adb) claim turns and can steal queued work. The same driver rearms the line before draining both rings.

The following wake path, counters and benchmarks describe `:native`.

1. The NIC requests receive and transmit completion interrupts. Its PCI line (INTx) is wired to GIC interrupt 36 on virtual CPU 0. Keel masks and acknowledges that line, then posts a notification to the device owner. Only that actor can rearm the line. The driver clears the device status and rearms **before** draining both rings. Several completions can share one interrupt.
2. A channel writer publishes its message and calls `cadet_signal` with a local selector. Selector 0 points down the stack and 1 points up. The board connects neighbors at boot. An actor cannot choose a destination by CPU or address space number.
3. A reader that finds no work calls `cadet_wait`. A pending signal makes the wait return immediately. Otherwise Keel parks the saved continuation, charges that turn and withholds the ready token until a notification arrives. On wake the reader rechecks its queues. Notifications can coalesce. The queues hold the actual data.
4. The [EL0 scheduler](../native/scheduler.c) chooses the CPU for the next turn. If the actor goes to sleep, the dispatcher registers that CPU with Keel. If the selected CPU is already waiting for an interrupt (`WFI`), a post sends a targeted interprocessor interrupt (IPI). An earlier post tells the CPU to check its queue again before sleeping.

**Zero idle ticks applies to the four actor grants.** The resident scheduler, serial pump and interrupt delivery use system CPU time outside those grants. Keel handles the peripheral interrupt between turns. A busy CPU 0 can therefore delay delivery until it returns to dispatch. There is no promised latency bound. The standalone peer records up to 160 turns per actor. The interactive session wraps the network trace and uses cumulative grant receipts.

## What wakes a quiet guest?

The old 500 µs timeout gave the serial service repeated chances to check for a byte, retry a loader handoff or finish a pending balance request. With no deadline and no input, all online dispatchers can now wait indefinitely. The timer still preempts a **running** actor when its turn or grant expires. The native REPL uses this same wait path. Explicit steal and recovery deadlines can request one-shot alarms while work remains outstanding.

| Source of work | How it reaches user space |
|---|---|
| Serial command | The board routes PL011 interrupt 33 to CPU 0. The [issuer](launch.c) sees the interrupt count change, reads the byte, and rearms after completing the request. |
| Packet or transmit completion | Interrupt 36 reaches CPU 0. The NIC actor wakes on its assigned CPU and drains the rings. |
| Newly eligible turn | The dispatcher asks Keel to wake the CPU it selected. An IPI is needed only if that CPU has committed to waiting. |

The [serial service](../native/serial.h) enables the receive FIFO and requests receive and timeout interrupts for short messages. It drains available bytes when loading an ELF. If input runs out or the transmitter is full it requests the corresponding interrupt and yields. A byte arriving while its line is masked keeps the receive level asserted. Rearming exposes it again. QEMU normally drains output immediately, so the test exercises receive backpressure and leaves the transmit-full branch unforced.

A balance request can name a frame that has yet to arrive. The issuer leaves the next command queued while it waits. Each dispatcher finishing work asks to revisit the issuer. If a different CPU already owns that service, the dispatcher leaves a recheck pending and continues. The owner must check again before releasing it. At boot, the dispatcher runs the requested loader and resumes the issuer directly, then wakes the queues chosen for the initial four turns.

Try `build/net/peer hvf sleep`. Read **common WFI** as the time since the last CPU entered an untimed wait, sampled when the interrupt arrived. It is a guest observation of the wait paths. It cannot tell which physical cores macOS put into a low-power state.

1. After 350 ms of silence, one serial byte requests balances. The peer requires one UART interrupt, no timed waits, no NIC interrupt, no IPI and no actor debit.
2. The peer lets the guest settle again for 120 ms. An unbound UDP datagram wakes it before any further serial input. The NIC interrupt must also see every online CPU waiting.
3. Two commands ask for balances after the next frame. The peer checks that neither gets an early reply. An ARP request then unlocks both replies in order without another serial write.
4. After another quiet interval, UDP must echo the uppercase result before the peer asks for balances. The guest returns to untimed waits on all CPUs and can shut down on a serial command.

## Measure a remote wakeup

Suppose CPU 1 delivers a message to UDP while UDP is parked on CPU 3. The sender uses the same local channel selector as before. Keel signals CPU 3 with GIC software interrupt 1 if it has committed to waiting. CPU 3's dispatcher checks its queue and chooses a turn. Several signals can share one interrupt. The [kernel notes](../kernel/README.md#how-does-one-cpu-wake-another) explain the races during migration and entry to sleep.

Run `build/net/peer hvf stack` to see the interrupt counts for every online CPU. For a repeatable comparison after building, run

```sh
./fnl net/bench.fnl hvf 8
```

The [benchmark](bench.fnl) runs four settings in the **same guest image**. All four use serial and NIC interrupts. The first two controls rely on timer waits of 500 µs or 50 µs to discover work queued by another CPU after startup. The other two use IPIs. Compare `ipi500` with the default `ipi` to isolate the cost of arming an idle timer while keeping the same user-space scheduler.

After integration, a [two-round check](../build/net/hvf/combined-bench.csv) on this Mac ran 32 fresh HVF boots across all four settings. Both default idle trials recorded 902 ms with all four CPUs waiting, zero timed waits and under 4 µs of QEMU CPU time. The first echoes after the pause took 0.273 and 0.392 ms. These are standalone peer measurements. In a separate [interactive walkthrough](../build/net/hvf/interactive.log), the same boot reported 845 ms of common wait, three UDP replies and a clerk result of 42.

Before the REPL integration, on this Mac with QEMU 11.1.3 and HVF, the [128 fresh boots](../build/net/hvf/bench.csv) gave these results. Round trips include host transport, guest scheduling and the full UDP echo. Times are medians unless indicated.

| Measurement | 500 µs timer | 50 µs timer | IPIs + 500 µs | IPIs, untimed |
|---|---:|---:|---:|---:|
| 64 bytes, sequential | 1.558 ms | 0.157 ms | 0.070 ms | 0.069 ms |
| 64 bytes, sequential, 95th percentile | 3.020 ms | 0.256 ms | 0.082 ms | 0.080 ms |
| 64 bytes, 10 ms between sends | 1.784 ms | 0.201 ms | 0.144 ms | 0.245 ms |
| First echo after a 900 ms pause and a serial read | 2.372 ms | 0.253 ms | 0.363 ms | 0.357 ms |
| 1,472 bytes, two outstanding, one-way payload rate | 9.86 Mbit/s | 88.06 Mbit/s | 205.34 Mbit/s | 173.88 Mbit/s |
| QEMU CPU time during 900 ms idle | 92.704 ms | 300.842 ms | 104.259 ms | <0.001 ms |

**The quiet guest saved host CPU time.** Sequential echoes were close in the two IPI runs. Echoes spaced 10 ms apart were slower without the alarm, and the measured large-payload rate was lower. This private QEMU link gives no hard latency bound or prediction for physical hardware.

Each setting ran eight rounds of four workloads. Each timed burst followed ARP and three warm-up echoes. The peer timed 32 round trips per burst with a monotonic clock and checked the replies. Each latency row pools 256 samples per setting except the first echo after a long pause, which uses eight. That pause ends with a serial balance read before the first send. The rate counts payload in one direction across the timed bursts.

On macOS the [peer](stack-peer.inc) samples the QEMU child’s user and system CPU counters immediately before and after the 900 ms pause. This excludes boot, teardown and the peer itself. The earlier benchmark estimated cost by subtracting whole runs, so use the new paired columns above for comparison. All eight untimed runs showed over 900 ms of common wait and zero timed waits. Reported QEMU CPU increments ranged from 0 to 458 ns, near the measurement floor. The counters measure CPU time. They cannot establish power consumption.

The peer requires two stable readings before starting the pause so a late transmit interrupt stays with the preceding exchange. It checks for zero NIC interrupts, zero IPIs and zero actor charges during the pause. The script writes individual round trips, interrupt counts, timed waits, common wait duration and CPU times to `build/net/hvf/bench.csv`.

## Check the whole path

```sh
build/net/peer tcg stack
./net/check.sh hvf 12 sleep
./net/check.sh tcg 12 sleep
./net/check.sh hvf 12 stack
./net/check.sh tcg 12 stack
```

The full test sends 40 frames. The per-actor counts explain where they went.

| Actor | Received | Replied | What happened |
|---|---:|---:|---|
| NIC | 40 | 31 | Transmitted one ARP reply, 12 pings and 18 UDP replies |
| IPv4 | 40 | 31 | Answered 13 directly, passed 22 to UDP and discarded five |
| UDP | 22 | 18 | Discarded four with a bad checksum, length or port |
| Application | 18 | 18 | Handled only accepted payloads |

The [peer checks](stack-peer.inc) cover empty, odd and full-length payloads, padding, both UDP checksum conventions for zero, and pairs of back-to-back requests. The peer verifies the returned bytes independently, checks activity on every online CPU and reconciles each actor's slice intervals with its grant. See [verification scope](../VERIFICATION.md#network-sleep-and-accounting) for the TLA+, Lean and SPARK checks.

This UDP profile has one interface with a fixed address and two reply services. It has no DHCP, IP forwarding, fragment reassembly, IP options, TCP or general sockets API. The older [hosted Space](../spaces/README.md) continues to use macOS TCP. The live desktop's `:shared` mount uses the [resident Station's guest UDP service](PAIR.md#persistent-station-space).
