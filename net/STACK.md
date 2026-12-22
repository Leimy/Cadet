# Native networking on four Keel CPUs

Send a message to the guest and watch four independent AArch64 programs handle it. Each is an **actor** with its own address space and CPU grant. Only one needs to know how a VirtIO network card works. An application can offer a service without knowing the machine's Ethernet address, choosing a source port or touching a device register.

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

**The interface owner pays to find out where a packet belongs.** A sender cannot select a payer by putting a port number in a packet. The [launcher](launch.c) starts the NIC, IPv4 and UDP actors with 80 ms each from a 240 ms interface allocation. The application has its own 60 ms grant. [These amounts](stack.h) are test policy. They are fixed for one boot and kept outside the SQLite ledger.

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

The interface pays for the return path too. The application pays when its own code runs, including processing any request that UDP accepts on a bound port. A stranger who knows a bound port can cause that work. This test has no per-client admission or rate control. If a grant runs out, Keel stops that actor. There is no automatic borrowing or restart here.

For each row the peer asks the issuer for parked balances after the driver has retired the expected frames. The final totals also include startup and shutdown. The idle check compares individual grant balances in ticks, so rounding to milliseconds cannot hide a debit. The peer controls the traffic between samples. These observations are separate reads of quiescent actors, with no global snapshot guarantee during concurrent arrivals.

## Follow one request

```text
Mac peer  ⇄  QEMU virtio-net-pci
                       ⇅  device queues and packet buffers
                 NIC driver       (address space 6)
                       ⇅  Ethernet frame
                 IPv4 actor       (address space 4)
                       ⇅  addresses and UDP datagram up, UDP reply down
                 UDP actor        (address space 8)
                       ⇅  local operation and payload up, payload down
                 application      (address space 10)
```

1. The [driver](nic.c) negotiates the device and posts four receive buffers. The card writes a frame into one of them. An interrupt wakes the driver, which copies the frame into a message for the IPv4 actor.
2. The [IPv4 actor](ipv4.c) [validates the headers](ethernet.h), answers ARP and ICMP Echo itself, and passes UDP traffic up without Ethernet padding. It remembers where to send the reply.
3. The [UDP actor](udp.c) checks the ports, length and checksum. Its two fixed bindings select `ECHO` on port 7000 and `UPPER` on 7001. The [application](service.c) receives just that operation and the data. It returns the bytes unchanged or converts ASCII lowercase to uppercase.
4. UDP builds a checksummed reply. IPv4 adds the return addresses and Ethernet envelope. The driver transmits it and waits for completion before recycling the buffer.

To change the application, edit [service.c](service.c) and run `./native/link.sh build/net/stack/service.elf net/service.c`. The next boot loads that file. The peer checks the expected answer, so change its [expectation](stack-peer.inc) too if you change the protocol.

## Where Keel stops

The [network image](stack-build.sh) enables [generic notifications](../kernel/notify.inc) in Keel's dispatcher and uses the ordinary timer and credit book. [Board setup](platform.c) runs once at boot. It assigns the NIC registers and eight pinned DMA pages to the driver. The SMMU limits the device to those eight pages. The [user-space launcher](launch.c) assigns the four slots in a fixed order and loads one ELF per slot through the [native loader](../native/loader.c). The ordinary REPL guest has no such device grant.

Adjacent actors share a [pair of message pages](channel.h). Each page has one writer and a read-only receiver. The writer fills a cell before publishing its sequence number. The reader copies it into private memory. The driver can have two frames outstanding. Even a discarded frame gets a local acknowledgement so its cell can be used again. A notification wakes the neighbor after publication. The bytes stay in user space. The [single-CPU experiment](README.md#follow-one-packet) separately explores lending a packet page in place.

## How the actors sleep

1. The NIC requests receive and transmit completion interrupts. Its PCI line (INTx) is wired to GIC interrupt 36 on virtual CPU 0. Keel masks and acknowledges that line, then posts a notification to the device owner. Only that actor can rearm the line. The driver clears the device status and rearms **before** draining both rings. Several completions can share one interrupt.
2. A channel writer publishes its message and calls `cadet_signal` with a local selector. Selector 0 points down the stack and 1 points up. The board connects neighbors at boot. An actor cannot choose a destination by CPU or address space number.
3. A reader that finds no work calls `cadet_wait`. A pending signal makes the wait return immediately. Otherwise Keel parks the saved continuation, charges that turn and withholds the ready token until a notification arrives. On wake the reader rechecks its queues. Notifications can coalesce. The queues hold the actual data.
4. The [EL0 scheduler](../native/scheduler.c) chooses the CPU for the next turn. If the actor goes to sleep, the dispatcher registers that CPU with Keel. If the selected CPU is already waiting for an interrupt (`WFI`), a post sends a targeted interprocessor interrupt (IPI). An earlier post tells the CPU to check its queue again before sleeping.

**Zero idle ticks applies to the four actor grants.** The resident scheduler, serial pump and interrupt delivery use system CPU time outside those grants. Keel handles the peripheral interrupt between turns. A busy CPU 0 can therefore delay delivery until it returns to dispatch. There is no promised latency bound. The test image records up to 160 turns per actor and is intended for bounded runs.

## What wakes a quiet guest?

The old 500 µs timeout gave the serial service repeated chances to check for a byte, retry a loader handoff or finish a pending balance request. With no deadline and no input, all four dispatchers can now wait indefinitely. The timer still preempts a **running** actor when its turn or grant expires. The change applies to this four-CPU network image. The separate native REPL image retains its original transport.

| Source of work | How it reaches user space |
|---|---|
| Serial command | The board routes PL011 interrupt 33 to CPU 0. The [issuer](launch.c) sees the interrupt count change, reads the byte, and rearms after completing the request. |
| Packet or transmit completion | Interrupt 36 reaches CPU 0. The NIC actor wakes on its assigned CPU and drains the rings. |
| Newly eligible turn | The dispatcher asks Keel to wake the CPU it selected. An IPI is needed only if that CPU has committed to waiting. |

The [serial service](../native/serial.h) enables single-byte receive interrupts. It drains available bytes when loading an ELF. If input runs out or the transmitter is full it requests the corresponding interrupt and yields. A byte arriving while its line is masked keeps the receive level asserted. Rearming exposes it again. QEMU normally drains output immediately, so the test exercises receive backpressure and leaves the transmit-full branch unforced.

A balance request can name a frame that has yet to arrive. The issuer leaves the next command queued while it waits. Each dispatcher finishing work asks to revisit the issuer. If a different CPU already owns that service, the dispatcher leaves a recheck pending and continues. The owner must check again before releasing it. At boot, the dispatcher runs the requested loader and resumes the issuer directly, then wakes the queues chosen for the initial four turns.

Try `build/net/peer hvf sleep`. Read **common WFI** as the time since the last CPU entered an untimed wait, sampled when the interrupt arrived. It is a guest observation of the wait paths. It cannot tell which physical cores macOS put into a low-power state.

1. After 350 ms of silence, one serial byte requests balances. The peer requires one UART interrupt, no timed waits, no NIC interrupt, no IPI and no actor debit.
2. The peer lets the guest settle again for 120 ms. An unbound UDP datagram wakes it before any further serial input. The NIC interrupt must also see four CPUs waiting.
3. Two commands ask for balances after the next frame. The peer checks that neither gets an early reply. An ARP request then unlocks both replies in order without another serial write.
4. After another quiet interval, UDP must echo the uppercase result before the peer asks for balances. The guest returns to four untimed waits and can shut down on a serial command.

## Measure a remote wakeup

Suppose CPU 1 delivers a message to UDP while UDP is parked on CPU 3. The sender uses the same local channel selector as before. Keel signals CPU 3 with GIC software interrupt 1 if it has committed to waiting. CPU 3's dispatcher checks its queue and chooses a turn. Several signals can share one interrupt. The [kernel notes](../kernel/README.md#how-does-one-cpu-wake-another) explain the races during migration and entry to sleep.

Run `build/net/peer hvf stack` to see the interrupt counts for all four CPUs. For a repeatable comparison after building, run

```sh
python3 net/bench.py hvf 8
```

The [benchmark](bench.py) runs four settings in the **same guest image**. All four use serial and NIC interrupts. The first two controls rely on timer waits of 500 µs or 50 µs to discover work queued by another CPU after startup. The other two use IPIs. Compare `ipi500` with the default `ipi` to isolate the cost of arming an idle timer while keeping the same user-space scheduler.

On this Mac with QEMU 11.1.3 and HVF, the [128 fresh boots](../build/net/hvf/bench.csv) gave these results. Round trips include host transport, guest scheduling and the full UDP echo. Times are medians unless indicated.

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

The [peer checks](stack-peer.inc) cover empty, odd and full-length payloads, padding, both UDP checksum conventions for zero, and pairs of back-to-back requests. The peer verifies the returned bytes independently, checks activity on all four CPUs and reconciles each actor's slice intervals with its grant. See [verification scope](../VERIFICATION.md#network-sleep-and-accounting) for the TLA+, Lean and SPARK checks.

This is one interface with a fixed address and two reply services. There is no DHCP, IP forwarding, fragment reassembly, IP options, guest TCP or general sockets API yet. The [hosted Space](../spaces/README.md) continues to use macOS TCP. Its traffic does not pass through this image.
