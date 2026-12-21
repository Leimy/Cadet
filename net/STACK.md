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

The peer waits for all four actors to park, waits another 350 ms, then sends a correctly checksummed UDP datagram to an unbound port. Next it asks for the guest's Ethernet address and sends a request to the uppercase service. This is one HVF run. Times and interrupt counts vary.

| Interval | NIC interrupts | Interface ticks | Application ticks |
|---|---:|---:|---:|
| Quiet for 351.3 ms | 0 | 0 | 0 |
| Unbound port 9999 | 1 | 1,152 | 0 |
| ARP | 2 | 1,308 | 0 |
| Bound port 7001 | 2 | 2,386 | 52 |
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
4. The [EL0 scheduler](../native/scheduler.c) chooses the CPU for the next turn. If the actor goes to sleep, the dispatcher registers that CPU with Keel. If the selected CPU is already waiting for an interrupt (`WFI`), a post sends a targeted interprocessor interrupt (IPI). An earlier post tells the CPU to check its queue again before sleeping. The 0.5 ms maintenance timer still serves the serial port. It cannot make a parked actor runnable.

**Zero idle ticks applies to the four actor grants.** The resident scheduler, serial pump and interrupt delivery use system CPU time outside those grants. Keel handles the peripheral interrupt between turns. A busy CPU 0 can therefore delay delivery until it returns to dispatch. There is no promised latency bound. The test image records up to 160 turns per actor and is intended for bounded runs.

## Measure a remote wakeup

Suppose CPU 1 delivers a message to UDP while UDP is parked on CPU 3. The sender uses the same local channel selector as before. Keel signals CPU 3 with GIC software interrupt 1 if it has committed to waiting. CPU 3's dispatcher checks its queue and chooses a turn. Several signals can share one interrupt. The [kernel notes](../kernel/README.md#how-does-one-cpu-wake-another) explain the races during migration and entry to sleep.

Run `build/net/peer hvf stack` to see the interrupt counts for all four CPUs. For a repeatable comparison after building, run

```sh
python3 net/bench.py hvf 8
```

The [benchmark](bench.py) runs three settings in the **same guest image**. The timer controls use 500 µs or 50 µs waits to find work queued by another CPU. The normal guest uses IPIs with a 500 µs maintenance wait. All three use the interrupt-driven NIC and the same four ELFs.

Results on this Mac with QEMU 11.1.3 and HVF across 96 fresh boots follow. Round trips include host transport, guest scheduling and the full UDP echo. Times are medians unless indicated.

| Measurement | 500 µs timer | 50 µs timer | Targeted IPI |
|---|---:|---:|---:|
| 64 bytes, sequential | 1.331 ms | 0.161 ms | 0.087 ms |
| 64 bytes, sequential, 95th percentile | 2.018 ms | 0.240 ms | 0.100 ms |
| 64 bytes, 10 ms between sends | 1.809 ms | 0.183 ms | 0.154 ms |
| First echo after a 900 ms pause | 1.998 ms | 0.237 ms | 0.300 ms |
| 1,472 bytes, two outstanding, one-way payload rate | 11.56 Mbit/s | 90.35 Mbit/s | 177.26 Mbit/s |
| Estimated host CPU during 900 ms idle | 177.3 ms | 376.7 ms | 176.9 ms |

Each setting ran eight rounds of four workloads. Each timed burst followed ARP and three warm-up echoes. The peer recorded 32 round trips per burst with a monotonic clock and checked the replies. Each latency row pools 256 samples per setting except the first echo after a long pause, which uses eight. That pause ends with a serial balance read before the first send. The rate counts payload in one direction across the timed bursts. The run uses a private QEMU Ethernet link and says little about sustained transfers or real hardware.

For the host CPU estimate, the script subtracts CPU time for a normal run from a paired run with a 900 ms pause. This includes QEMU and peer processes and varies with host activity. The 0.4 ms difference between the IPI and slow timer estimates is within that variation. The [peer](stack-peer.inc) requires two stable readings before starting the idle interval so a late transmit interrupt stays with the preceding exchange. During the pause it checks for zero device interrupts, zero IPIs and zero actor charges. The script writes the individual times and interrupt counts to `build/net/hvf/bench.csv`.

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
