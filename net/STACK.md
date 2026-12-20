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

1. The [driver](nic.c) negotiates the device and posts four receive buffers. The card writes a frame into one of them. The driver copies the frame into a message for the IPv4 actor.
2. The [IPv4 actor](ipv4.c) [validates the headers](ethernet.h), answers ARP and ICMP Echo itself, and passes UDP traffic up without Ethernet padding. It remembers where to send the reply.
3. The [UDP actor](udp.c) checks the ports, length and checksum. Its two fixed bindings select `ECHO` on port 7000 and `UPPER` on 7001. The [application](service.c) receives just that operation and the data. It returns the bytes unchanged or converts ASCII lowercase to uppercase.
4. UDP builds a checksummed reply. IPv4 adds the return addresses and Ethernet envelope. The driver transmits it and waits for completion before recycling the buffer.

To change the application, edit [service.c](service.c) and run `./native/link.sh build/net/stack/service.elf net/service.c`. The next boot loads that file. The peer checks the expected answer, so change its [expectation](stack-peer.inc) too if you change the protocol.

## Where Keel stops

The [network image](stack-build.sh) reuses Keel's entry, dispatch and accounting code. [Board setup](platform.c) runs once at boot. It assigns the NIC registers and eight pinned DMA pages to the driver. The SMMU limits the device to those eight pages. The [user-space launcher](launch.c) assigns the four slots in a fixed order and loads one ELF per slot through the [native loader](../native/loader.c). The ordinary REPL guest has no such device grant.

Adjacent actors share a [pair of message pages](channel.h). Each page has one writer and a read-only receiver. The writer fills a cell before publishing its sequence number. The reader copies it into private memory. The driver can have two frames outstanding. Even a discarded frame gets a local acknowledgement so its cell can be used again. No packet handling requires a new system call. The [single-CPU experiment](README.md#follow-one-packet) separately explores lending a packet page in place.

Each actor has **250 ms of guest CPU time** for the whole run. The [user-space scheduler](../native/scheduler.c) can move actors between CPUs. Keel charges each actor for its own turns, including polling. These are boot grants with no SQLite sponsor transaction. A busy wait costs credit even on an idle link, so this image is for short exchanges. A persistent service needs a way to sleep until a packet or a message arrives.

## Check the whole path

```sh
build/net/peer tcg stack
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

The [peer checks](stack-peer.inc) cover empty, odd and full-length payloads, padding, both UDP checksum conventions for zero, and pairs of back-to-back requests. The peer verifies the returned bytes independently, checks activity on all four CPUs and reconciles each actor's slice intervals with its grant. See [verification scope](../VERIFICATION.md#network-message-channels) for the TLA+, Lean and SPARK checks.

This is one interface with a fixed address and two reply services. There is no DHCP, IP forwarding, fragment reassembly, IP options, guest TCP or general sockets API yet. The [hosted Space](../spaces/README.md) continues to use macOS TCP. Its traffic does not pass through this image.
