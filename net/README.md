# Ping Cadet through two EL0 actors

For the **native guest** with a loadable VirtIO driver, IPv4, UDP and an application, start with [Native networking on Keel](STACK.md). This page covers the earlier single-CPU packet loan experiment.

Cadet answers ARP and IPv4 ICMP Echo at **192.0.2.2**. A [host peer](peer.c) at 192.0.2.1 sends Ethernet frames to QEMU over a private socket pair. It checks the replies independently of the guest's serial output. No host interface, routing change, LAN access or root privilege is needed. The address exists only on that link, so the Mac's usual `ping` command has no route to this guest.

```
host peer ── Ethernet ── QEMU virtio-net-pci
                                  │ DMA through SMMUv3
                        EL0 VirtIO driver
                         │              ▲
                    OFFER│              │DONE
                         ▼              │
                        EL0 IP actor (ARP, IPv4, ICMP)
```

This is a dedicated single-CPU guest. The [hosted Space](../spaces/README.md) still uses host TCP. This image has no TCP, UDP, DHCP, IP forwarding or distributed Space service.

## Follow one packet

1. The [driver](driver.c) owns two rings and posts four receive buffers, one per 4 KiB page. After a completion it calls `OFFER` with a page index, frame length and loan number.
2. [Keel](port.c) withdraws the page from the driver and device mappings, waits for translation synchronization and maps it at the IP actor's fixed slot. Keel changes address spaces and passes the length and loan number in a register.
3. The [IP actor](packet.c) checks the frame and writes the reply headers in place. The ICMP payload stays where the NIC put it. In the `yield` image the actor also gives the driver one turn after checking each valid ICMP request. The driver polls the rings and resumes the IP actor. The page stays with the IP actor during that turn.
4. `DONE` returns the page with a reply length, or zero for a drop. Keel restores the original mappings. For a reply the driver clears the VirtIO header, transmits from that page and waits for completion before recycling it.

There is one outstanding loan. Zero-copy here describes the payload crossing the two guest actors. It says nothing about copies inside QEMU or the host. The switch is cooperative and the driver still polls.

## Run on Apple silicon

From the Keel project directory, use the existing `KEEL_TOOLS` cache or run [tools.sh](../tools.sh) once to populate `.tools`. Install a host C compiler and QEMU with the Arm virt machine, SMMUv3 and VirtIO PCI. The repeat script uses `timeout`. Tested with QEMU 11.1.3 and GNAT FSF 16.1.0.

```sh
./net/build.sh
build/net/peer hvf echo
build/net/peer hvf yield
./net/check.sh hvf 12 traffic
./net/check.sh tcg 12 traffic
./net/prove.sh
```

Use `tcg` in place of `hvf` for software emulation. Each call to the peer launches a fresh VM and waits for it to exit. The build leaves images, ELF files, linker maps and disassembly under `build/net/`. Each repeat run saves UART and peer output in `build/net/<accelerator>/<mode>-<round>.log`. The `traffic` selection runs only `echo` and `yield`. Omitting the selection also runs the three device test cases.

## Two-actor results · 18 December 2026

| Image | HVF boots | TCG boots | Loans per boot (L) | Actor switches (C) | Translation syncs (T) |
|---|---:|---:|---:|---:|---:|
| `echo` | 12 | 12 | 16 | 32 | 32 |
| `yield` | 12 | 12 | 16 | 56 | 32 |

The host checked all 576 echo replies in these 48 boots. Each boot also answered one ARP and dropped three bad frames. Twelve pauses added 24 actor switches without an extra page transfer. UART prints the counts in hexadecimal. These runs cover ordinary queue completions and voluntary pauses. The earlier HVF timing discrepancy in the separate device test remains unresolved.

## Historical single-actor results · fd20ed2

| Test | HVF boots | TCG boots | What the peer required on every boot |
|---|---:|---:|---|
| `echo` | 32 | 6 | ARP reply, 12 matching echoes, 3 malformed frames discarded, a delivered interrupt and no SMMU event |
| `fence` | 32 | 6 | SMMU stage-2 write fault for stream 8 at `0x4008f000` and 4,096 guard bytes unchanged |
| `unbound` | 32 | 6 | EL1 rejects the device without `ACCESS_PLATFORM` before EL0 starts |

The echo runs returned 456 of 456 requests. The peer varies odd and even payload lengths through a 1,500-byte IP packet. It checks addresses, checksums, identifier, sequence and payload. It also injects a bad ICMP checksum, bad IPv4 checksum and a truncated frame. The RX and TX totals of 16 and 13 force both eight-entry rings to wrap.

A sample of the two successful data paths follows. The first three lines come from an echo boot. The last four come from the separate fault test.

```text
ARP 192.0.2.2 is at 52:54:00:ca:de:01
1480 bytes from 192.0.2.2  icmp_seq=12  ttl=64
PASS 12/12 echoes and 3 drops
UART S0000000800000010
UART W0000028000000000
UART A000000004008f000
UART G0000000000000001
```

`S` encodes the stream and fault type, `W` establishes a stage-2 write, `A` identifies the device address and `G` reports a full guard-page comparison. The guard is a disposable EL1 page inside the VM. The negative test deliberately gives the receive queue its numeric address, then sends a real ARP request. A CPU access fault alone would tell us nothing about the NIC.

## Who has which authority?

The [boot code](entry.S) enters EL0 in the driver. It starts with three local selectors at epoch 1. The IP actor has its own page tables, stack and saved registers. It first runs on `OFFER`. This experiment has no general delegation table or independent supervisor.

| Selector | Live authority | Authority retained by EL1 |
|---|---|---|
| 1 · device | Access four BAR4 pages for common configuration, ISR, device configuration and queue notification | PCI configuration, bus mastering, SMMU configuration and stream table |
| 2 · pool | Read and write the 32 KiB pool except the page on loan | Pin the physical pages and transfer one packet page at a time |
| 3 · interrupt | Read the notification counter and request rearming after acknowledging the ISR | Route and mask interrupt 36, acknowledge the GIC and verify the live grant |

[SPARK](lease.ads) checks the selector tuple and epoch for `BIND`, the live interrupt grant for `NOTIFY` and the live device grant for `REVOKE`. [EL1](port.c) installs the CPU mappings and enables bus mastering after a successful bind. The driver can then run the queues directly. Keel does not inspect every descriptor. Five expected read faults exercise access to the BAR and pool before binding and after retirement, and to the guard while live. Eight rejected calls exercise wrong selectors, stale epochs and use after retirement. `LOG`, `FAULT`, `FINISH` and the expected-fault handler are test instrumentation.

[The EL0 driver](driver.c) negotiates modern VirtIO, configures two split virtqueues, posts RX buffers and kicks the device. EL1 masks the level-triggered INTx interrupt and increments a counter. EL0 polls that counter by SVC, reads the ISR and requests rearming. It polls TX completions. There is no blocking receive or integration with the multicore scheduler yet.

## Why a CPU mapping is insufficient

A CPU page table limits instructions executed by the driver. A NIC performing DMA is a different memory requester. If it could address all RAM, an untrusted driver could turn an RX buffer into a kernel write. The [IOMMU isolation discussion in VFIO](https://docs.kernel.org/driver-api/vfio.html) explains why device topology and isolation groups matter.

This test fixes the [QEMU Arm virt topology](https://www.qemu.org/docs/master/system/arm/virt.html#smmu-configuration) to `iommu=smmuv3` and a single PCI function at `00:01.0`. EL1 keeps bus mastering disabled while installing a stage-2 translation for stream 8. The table allows only the following device addresses.

| Device address, inclusive | Guest physical address, inclusive | Access |
|---|---|---|
| `0x00200000–0x00207fff` | `0x4009a000–0x400a1fff` | Read and write |
| Everything else | No mapping | Translation fault |

The [linker](map.ld) checks the physical layout. The [table builder](lease.adb) initializes all 1,536 entries, including invalid ones. EL1 checks that [VirtIO ACCESS_PLATFORM](https://docs.oasis-open.org/virtio/virtio/v1.2/virtio-v1.2.html) is offered. The driver negotiates it. Isolation depends on the platform actually routing DMA through the configured SMMU. A feature bit or a promise from EL0 cannot establish that. Both accelerators use the QEMU device model. Neither test validates a physical IOMMU, noncoherent DMA, isolation between PCI peers or a malicious hypervisor.

### Revocation has two separate effects

1. Stop the holder issuing new work. The driver voluntarily calls `REVOKE`. EL1 masks the interrupt, disables PCI bus mastering and memory decoding, reads back the command register, removes CPU access, invalidates CPU translations and rejects further use.
2. Account for work already accepted. The device may still hold a translated write. Keel leaves the DMA mapping intact and keeps the pool pinned for the VM's remaining lifetime. The actor cannot rebind. This costs 32 KiB per retired instance in this one-shot design.

A reusable grant needs a trusted way to stop or reset the device, drain pending transactions and complete translation invalidation before handing the pages to another owner. An uncooperative driver also needs an independently scheduled revoker. Until those exist, avoid lending other actors' pages to this driver. Even a confined NIC can corrupt its own pool, drop traffic or consume time.

## What we checked

- GNATprove discharged 97 checks across [Space_Guard](space_guard.ads), [Lease](lease.ads), [Pages](../mmu/pages.ads) and the native UDP actors' [Datagrams](datagrams.ads) unit. The proof covers the grant and loan predicates and initial table contents. It assumes the intended descriptor encoding, linker placement and correct calls from C.
- [Dma.tla](model/Dma.tla) explores one outstanding request and a one-shot grant. TLC visited eight distinct states. Five mutations expose missing platform checks, unrestricted DMA, premature page reuse, retained BAR access and stale interrupt rearming. The premature reuse trace is `Bind → Issue → Revoke → Complete`.
- [Dma.lean](model/Dma.lean) proves the page range of successful abstract translations and confinement of arbitrary finite lists of pending writes across retirement, assuming the modeled pinning rule. Both named results are axiom-free. See the [verification report](../VERIFICATION.md) to run the full suite.

The models abstract hardware behavior. They do not verify the C or assembly, SMMU register programming, ARM ordering, queue liveness or driver availability.
