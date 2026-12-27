# Send UDP between two Keel guests

What can the sender learn when the receiver runs out of CPU time? **It knows only that it is still waiting.** In this experiment one guest receives a request, spends its last tick and keeps the partial computation. Renewing its grant lets the reply reach the original caller. We can then deliberately lose another packet and compare the two observations.

## Keep a Station running

The resident receiver runs one headless Keel guest under your account. Starting another desktop, closing the laptop or switching clients leaves this guest in place.

**Connecting to an existing Fennel Station?** Use [Preview 4](../release/README.md#connect-to-a-fennel-station). Only the Station owner needs the setup below.

For a new Station, use the [matching source](https://github.com/Leimy/Cadet/tree/v0.1.0-alpha.4) on an Apple silicon Mac. Prepare [the build tools](../README.md#reproduce-on-apple-silicon), run `./tools.sh` and install Homebrew QEMU for `--portable`. Replace `stud1.local` with the receiving Mac's hostname. Check that you can log in with key-based SSH. The receiver needs Apple silicon and enough CPUs for the count you select.

For an existing Fennel receiver, check its status first.

```sh
./fnl net/stationctl.fnl status stud1.local
```

When upgrading from Preview 3, disconnect clients and stop the Python receiver using the [previous checkout](https://github.com/Leimy/Cadet/blob/v0.1.0-alpha.3/net/PAIR.md#keep-a-station-running). Back up `~/.cadet-station/shared.raw` and `sponsors.raw` together on the receiver after it stops. The new runtime reuses both disks. A live receiver keeps its current runtime until stopped.

For an upgrade from a hosted Station database, close connected desktops and run `./fnl net/stationctl.fnl stop stud1.local` first. The [volume importer](shared.fnl) copies a closed legacy database into a new raw disk once. Keep the old file as a backup. Upgrade both ends together.

For first installation or a new boot after stopping the receiver, build locally and run the following. Omit `--cpus 36` for the four-CPU default.

```sh
./display/live-build.sh
./spaces/repl.sh --build
./fnl net/stationctl.fnl start stud1.local --cpus 36 --portable
```

The [owner command](stationctl.fnl) uses existing IPv4 SSH access and sends the same pinned Fennel runner as the checkout. No interpreter install is required on the second Mac. `--portable` includes Homebrew QEMU and its libraries. The [receiver](resident.fnl) runs independently of the launching SSH process. A lock prevents a second start from replacing an active runtime. No system service or login item is installed. After a reboot of the receiving **Mac**, start it again. That creates a new guest boot.

Connect with the [Mac app](../mac/README.md#talk-to-a-station) for UDP echo and uppercase. For Space reconciliation, use the [Drawterm walkthrough](../display/README.md#fund-the-network-actors) from a prepared checkout.

```sh
./display/terminal.sh --live --fresh --station stud1.local
```

The [Fennel control script](station.fnl) runs on the remote Mac. The resident guest has five service actors. Four handle packets. A separate [bookkeeper](station-book.c) owns the sponsor ledger. The `interface` sponsor starts the NIC, IPv4 and UDP actors with 250 ms of CPU time each. The `service` sponsor provides 250 ms to the application. Attaching a client spends none of the bookkeeper's budget.

Run `status` to compare `remaining_ms` (live credit) with `ledger.accounts` (durable nanoseconds per actor). A grant stays `held` until renewal or retirement, even as the actor runs. `spent` counts settled usage. `attempt` increases on each grant and survives reboot. `bookkeeper.remaining_ticks / bookkeeper.frequency` gives the bookkeeper's remaining CPU seconds.

* `./fnl net/stationctl.fnl refuel stud1.local` renews each exhausted actor for 250 ms. Active grants stay untouched. Use `--sponsor interface` to bring up packet delivery alone or `--sponsor service` to resume the application. The guest can finish a request it already accepted. A frame sent before the NIC initializes may be lost.
* `./fnl net/stationctl.fnl stop stud1.local` refuses while clients are attached. After they leave, it settles the remaining grants and stops the receiver. The [account totals](../sql/README.md#the-resident-station) stay on disk.
* This prototype requires SSH access to the owning account. Use it with trusted clients. It provides no separate remote user identities. The resident UDP route carries echo (7000), uppercase (7001) and Space reconciliation (7002). SSH access to the owner account carries administrative authority independently of that route.

### How a reply finds the right client

The Mac accepts up to eight simultaneous attachments, each with one request outstanding. There is no public control listener. A private Unix socket accepts a connection from each SSH session. Each gets a fresh session identifier and a UDP socket connected to its client address and port. A small bidirectional UDP exchange checks the path before the client VM starts. Only this setup exchange may retry. A host heartbeat on SSH every 30 seconds lets an abandoned route expire after 120 seconds of silence. No heartbeat calls into Keel or spends an actor grant. With no attached clients the host waits for events.

Two fresh clients can both send from port 40001 with the same virtual addresses. The [switch](carrier.fnl) gives each admitted frame a unique Ethernet source address with a 40-bit counter. The guest [replies to that address](ethernet.h). The switch restores the client's virtual MAC on the way out. The IP packet, UDP ports and application bytes remain intact. The switch consumes the return address once, forgets it on detach and refuses counter wrap. An old reply cannot follow a new attachment. This is a point-to-point virtual Ethernet service for UDP, with no general IP routing or durable reply mailbox.

Run the [overlap and reconnect test](check-resident.fnl) against a running Station. Omit the hostname to use a disposable local receiver. The second command checks delayed and reordered replies without booting a guest.

```sh
./fnl net/check-resident.fnl stud1.local
./fnl net/check-switch.fnl
```

## Persistent Station Space

[Try the two-window walkthrough](../display/README.md#work-offline-with-a-station-space). The [Station application](space-service.c) inside Keel opens SQLite through the [Cadet VFS](../sql/vfs.c). The receiving Mac supplies QEMU with `~/.cadet-station/shared.raw`. Compare `space` and `cursor` in `status` before and after a restart. The boot ID and grants change, while the Space identity and committed revisions survive. See [volume layout, migration and limits](../sql/README.md#the-resident-station).

The [Fennel adapter](../spaces/shared.lua) mounts this parent for the connected owner as `:shared`. Each desktop keeps its fork point, branch ID, deletion markers and journal locally. Only a resident attachment provides this mount. Both desktops share owner authority. Each side pays for its own guest network actors. The receiver's application grant covers SQLite and the block driver. The Mac runs Fennel, QEMU and the Ethernet relay. The guest bookkeeper pays for its own disk traffic.

**Follow a merge.** The local REPL asks its [guest application](client-service.c) to send a tagged request. The two VirtIO NICs exchange UDP via the Mac relays. The receiver's [UDP actor](udp.c) delivers port 7002 to the [Station application](space-service.c). The actor starts a SQLite transaction, reads the current row, checks the [SPARK merge rule](space_guard.ads) and writes only if accepted. A success response goes back through the guest stack after the SQLite commit. The sending guest checks the UDP ports, checksum and 128-bit request tag before releasing the reply.

One page carries a random candidate ID for first creation. The reverse page carries read-only diagnostics such as the SQLite version and block counters. Neither participates in a merge. The receiver sleeps between requests. This is a single-authority Space with offline forks.

1. A fork reads up to three rows per UDP reply. If the cursor moves between pages, the client discards the partial snapshot and retries.
2. `c.diff` compares each edited key against its base and the current parent. `c.merge` rechecks the plan. The guest checks the Space ID, current cursor and inherited revision. Each selected key commits independently. If the cursor moves, the client rereads and replans. After four attempts it may return `retry`. Other keys can succeed independently.
3. The latest operation ID and value let a client recognize a lost reply while its change is still current. After another change the client sees the new state and must reconcile. This is no permanent receipt history.
4. A delete leaves one revision marker for that name. A writer that saw the key must match its live revision. A writer that saw absence may create only while the key is still absent and its last deletion is no newer than the fork. Local compaction preserves this rule. The Station retains one row per distinct key, including deleted names. Arbitrarily old offline forks make it unsafe to forget these markers without a retirement protocol.

This first mount publishes scalar data. Keep formulas, program blobs, dependency history and capabilities local. Reconnect explicitly by reopening the saved desk. A successful local write needs no remote acknowledgement. A disconnected merge has an uncertain outcome until you inspect the parent and retry.

Run `./fnl net/check-shared.fnl stud1.local` against a resident Station or omit the host to use a disposable local one. The test removes the live keys it creates and leaves their deletion markers. A disposable receiver restarts during the test. To reboot the remote Station as well, [see the recovery test](../sql/README.md#the-resident-station).

## Connect a live desktop

For the [native Mac app](../mac/README.md#talk-to-a-station), run `/Applications/Cadet.app/Contents/MacOS/Cadet --station stud1.local` after installation. It attaches to the same resident for UDP echo and uppercase. The following commands use the reference desktop.

To type your own requests while the clocks and simulation run, follow [Send UDP from Drawterm](../display/README.md#send-udp-from-drawterm). For a separate **temporary** receiver use `--peer stud1.local --peer-cpus 36 --portable` on the live desktop command. Use `--station stud1.local` to share the running one. The local desktop keeps its existing kernel, serial actor and scheduler group. The [launcher](client.fnl) starts a headless `:network` Station on the peer using the same kernel and a separate temporary collection. The [receiving owner](station.fnl) funds four EL0 actors, including the normal [service ELF](service.c) without the deliberate delay in the experiment below.

**What crosses the LAN?** The [relays](relay.fnl) run on the Macs. Each sees a private QEMU socket and one connected UDP socket. They forward Ethernet frames between the guest NICs. The inner guest addresses remain `192.0.2.1` and `192.0.2.2`. The outer UDP packets use the Macs' LAN addresses and ephemeral ports. SSH carries deployment, endpoint setup, heartbeats and observations. All Space reads, proposals and receipts travel as guest UDP payloads. The host relays authenticate resident packets with HMAC-SHA256 using a per-attachment key delivered over SSH. This gives no confidentiality. Use a trusted network.

A resident session authenticates the direction, sequence number, frame length, part index and bytes with a 32-byte tag. A disposable peer uses a 16-byte session identifier instead. A 1,514-byte frame would otherwise exceed a 1,500-byte path MTU once wrapped. We saw the return path stop delivering at 1,407 application bytes. Each packet now carries at most 1,200 bytes of frame data. One or two packets reconstruct one whole frame. The receiver retains at most one partial frame, accepts either order and discards repeated parts and earlier sequences. The temporary peer offers no sender authentication.

**Who waits?** A new request may wait up to 350 ms for a local relay notification while the desktop continues. Only a result validated by the client's guest actors can be collected. On a pending result, `(c.udp)` checks once. A second send cannot replace the pending request. Loss of either part may leave the request pending until disconnect. A clean shutdown settles each host's grants separately.

To repeat the [two-Mac checks](../VERIFICATION.md#udp-between-guests), use a disposable Drawterm session. The second command checks the frame transport locally without booting a VM.

```sh
./display/terminal.sh --check-live --cpus 10 --peer stud1.local --peer-cpus 36 --portable
./fnl net/check-carrier.fnl
```

## Try it

Build from the Keel directory with the [native toolchain](../README.md#reproduce-on-apple-silicon). Both guests default to four virtual CPUs. `CADET_CPUS` sets the default for both. `CADET_PEER_CPUS` overrides it for the receiver. Explicit flags take precedence. Start on one Mac with loopback if you like.

For two guests on the [desktop's SPARK kernel](STACK.md#run-the-stack-on-the-desktop-kernel), run

```sh
./net/initial/build.sh
./fnl net/duet.fnl --initial --cpus 10 --peer-cpus 4 --drop
```

The receiving application uses its last millisecond mid-request. Both REPLs check for unchanged actor credit and scheduler turn counts while waiting. A new grant lets the original reply arrive. The pair then checks a binary echo and deliberately drops a packet. Add `--pause` to hold the receiver at zero. Use `--accel tcg` for emulation. `--initial` skips the clerk exercise. Shared dispatch exhaustion (`--system`) and the Drawterm monitor (`--drawterm`) require the older mixed guest.

For the mixed guest and the measurements below, run

```sh
./native/build.sh
./fnl net/duet.fnl --drop
```

For two Apple Silicon Macs with an existing IPv4 SSH connection, put the receiving guest on the second machine.

```sh
./fnl net/duet.fnl stud1.local --portable --cpus 10 --peer-cpus 36 --drop \
    --message 'Hello from 10 CPUs to 36!'
```

* `--cpus` sets the sender size and `--peer-cpus` sets the receiver size. Both accept 4–36. Each guest boots the same image once. The Mac schedules the QEMU threads and can run other work on the same cores.
* `--portable` includes a temporary copy of the local Homebrew QEMU, its device ROMs and libraries. Omit this flag when the remote Mac already has a suitable QEMU. The [bundle](bundle.fnl) contains the test runtime, guest image, receiver programs and test scripts. Each session creates its own temporary Space collection and SQLite ledger. Saved Spaces stay on their original machines. The remote process removes its temporary directory on normal exit.
* `--system` also [exhausts dispatch credit](#exhaust-the-receivers-dispatch-credit) before the application gets the packet.
* `--drawterm PATH` displays [both guests on the sending Mac](DRAWTERM.md) using a Cocoa Drawterm with `-D`.
* `--pause` lets you decide when to renew the frozen application. Press Return after seeing both quiet readings. Add it to the command above to leave both guests sleeping while you decide.
* `--drop` discards a third request at the receiving Mac before delivery to the guest NIC. Without it the test ends after the two successful exchanges.
* `--message` supplies the first request. Use up to 1,200 printable ASCII characters. A second request always exercises binary data, including embedded zeros. Both guests use HVF by default. Add `--accel tcg` for software emulation.

The Macs need to be able to exchange unicast IPv4 UDP on ephemeral ports. Use a trusted test network and non-sensitive messages. The **data path is unencrypted**. SSH carries setup, commands and observations. Each relay connects its UDP socket to the other endpoint and uses a fresh session identifier to separate runs. There is no permanent service, host interface or forwarding rule.

## Exhaust the receiver's dispatch credit

```sh
./fnl net/duet.fnl stud1.local --portable --cpus 10 --peer-cpus 36 --system --drop
```

The receiving REPL starts the [system allowance](../BUDGETS.md) with a single tick. One dispatch lets the NIC receive the frame. IPv4 has to wait. The serial operator sees `:system-blocked` and requests an early refill. In a [two-Mac run](../build/net/system-drawterm.log), `waiting-mask 4096` meant CPU 12 was waiting. The recovery operation cost 114 ticks (4.75 µs at 24 MHz). Retrying the same refill returned `:duplicate`.

The application then exhausted its separate 1 ms grant. While it waited, every CPU on each machine ran a clerk. Both guests spent more than 300 ms with all CPUs simultaneously asleep. The receiver still reported one timed wait, the one armed before recovery. The sender reported zero. Refueling the application produced the original reply. Neither relay repeated the request. With `--pause` the interactive pause comes **after** the system refill, when waiting for the application sponsor.

## Read the result

The [Fennel program](pair.fnl) runs separately on each Mac. Each `ready` line gives the local boot ID, QEMU PID, vCPU count and guest clock frequency. The following observations come from [a 10-to-36 run](../build/net/stud1-smp-final.log) with HVF on both Macs. Both guest counters ran at 24 MHz.

| Observation | Meaning |
|---|---|
| `server exhausted 1 0 1000000` | The NIC accepted one frame. Zero frames finished. SQLite charged exactly 1,000,000 ns to the receiving application’s sponsor. |
| `client pending 0 0` | The sender has received zero frames and completed zero requests. Asking again leaves the original request in place. |
| `client clerk 42 6252 cpus 10` and `server clerk 42 24182 cpus 36` | While the receiver was blocked, every CPU ran a clerk. The billing sponsors spent 6,252 ns and 24,182 ns in total, respectively. |
| `client quiet 315600 0 0 true` | All ten sender CPUs spent 315,600 µs waiting together. There were zero timed waits, zero completed requests and one pending request. All 36 receiver CPUs were waiting together for 317,630 µs. |
| `server refueled 1 1 41` | After the new grant, one received frame had completed. The final number is the new ledger attempt ID. |
| `client collected 1 25 HELLO FROM 10 CPUS TO 36!` | The original 25-byte request completed on the first boot. Each relay counted exactly one request and one reply. |
| `client collected 2 1197 binary` | A 1,197-byte echo also passed on a different UDP port. |
| `server discarded 2 2` and `client pending 2 2` | The third datagram reached the receiving Mac. The harness discarded it. Both guests still show two received and two completed, and the sender is waiting. |

The clerk test submits **one job at a time** around each guest's queues, verifies the CPU number, boot and result in each receipt, and reconciles all charges to the local sponsor. Each secondary must have received an interprocessor interrupt. Every eight writes, the test compacts the private quote to make room for more results. This checks reachability across all three interrupt groups. Each guest still has eight concurrent clerk slots.

The quiet measurement ends on the next serial interrupt. It uses the **last** CPU to enter an untimed wait. The test also checks that per-CPU IPI counters and actor balances stayed unchanged across the pause. Both guests returned to untimed waits after the traffic. A timer can still interrupt a running actor at its deadline.

The receiver has a local explanation for the first delay. Its `(cadet.network)` shows `received` ahead of `frames` and an exhausted application. In the second delay its actor is funded and the NIC never saw a third frame. Only the test controller can correlate these observations across the two machines. No budget receipt is sent to the remote caller.

## Who pays when a packet stalls?

Each Mac has its own persistent sponsor accounts for the lifetime of the test directory. On each side `interface` reserves 200 ms apiece for the NIC, IPv4 and UDP. The sender's application gets 150 ms from `caller`. The receiver's application starts with 1 ms from `web`. Its [test ELF](service.c) performs a fixed loop on the first uppercase operation to make the timer fire inside the handler. The ordinary REPL service omits that loop.

The sender's paired `(cadet.udp 7001 text)` starts one exchange and returns `pending`. Calling `(cadet.udp)` checks for a reply without sending again. While the request is pending a second send cannot replace it. During the quiet interval both guests' actor balances stay unchanged. The Mac relay, serial endpoint and resident dispatcher remain outside these grants.

The receiver first tries to renew with insufficient credit and then repeats the initial grant ID. Both attempts leave the application frozen. These are the operations that finally let the handler continue, executed in the **receiving** Fennel session.

```fennel
(cadet.deposit :web 150 :again)
(cadet.refuel :application :web 150 :second)
```

Keel resumes the interrupted instructions. No guest restarts and no incoming frame is reinjected. Disconnect releases unspent allowances and drops any outstanding exchange. The [ordinary single-guest REPL](STACK.md#use-the-repl-and-the-nic-together) still uses the hosted Ethernet peer and returns a reply synchronously when possible.

## Follow the bytes

```text
sender guest         192.0.2.1                       192.0.2.2       receiver guest
application → UDP → IPv4 → VirtIO ─── Ethernet frame ───→ VirtIO → IPv4 → UDP → application
application ← UDP ← IPv4 ← VirtIO ←── Ethernet frame ──── VirtIO ← IPv4 ← UDP ← application
```

1. The sender’s serial issuer places an operation and the message in the driver's existing read-only command mapping. The [driver](client-nic.c) passes it up the actor chain. The [client application](client-service.c) records the expected answer in private memory and submits its request.
2. The [UDP actor](client-udp.c) selects a source port and builds the segment and checksum. The [IPv4 actor](client-ipv4.c) supplies the Ethernet and IP headers. The driver submits a VirtIO transmit descriptor.
3. Each [host relay](relay.fnl) moves whole Ethernet frames between a private QEMU socket and the point-to-point UDP link. It checks addresses, lengths, ports and checksums. It compares frame CRCs and counts across machines. The guest UDP payload is carried inside that frame.
4. The receiving [driver](nic.c), [IPv4](ipv4.c), [UDP](udp.c) and [application](service.c) handle the request and produce the reply. The sender's guest validates the return addresses, ports, checksum and application bytes before exposing the result through the serial issuer.

Both sides boot the same image with different EL0 programs. Keel supplies notifications, saved continuations and CPU accounting. The [CPU startup and interrupt targeting](../kernel/README.md#how-many-cpus-can-boot) are generic. The issuer and scheduling policy run in EL0.

## Limits

This is a single outstanding request over a fixed point-to-point link. The sender has no timeout or automatic retry. A lost datagram can leave it waiting until disconnect. A delayed reply with the previous destination port cannot complete the next request. Ports eventually wrap. General duplicate suppression, reliable delivery and authenticated peer identity would need additional protocol work. A real sender with retries would need to consider whether repeating an operation could repeat its effects.

The [pair model](../VERIFICATION.md#udp-between-guests) checks the distinction between a suspended receiver and loss. The test exercises one retained packet. It makes no promise that a stalled receiver could retain an arbitrary burst.
