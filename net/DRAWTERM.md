# Watch two Keel guests in Drawterm

The local Mac can show a receipt from **every CPU** while the receiving application has no credit. That gives us a useful first graphics program. You can see that a stalled packet and a stalled machine are different things.

## Open a window

Use the modified Cocoa Drawterm that supports `-D` from the native Active Oberon project. The command below assumes its executable is in `~/srcs/drawterm`. It also needs the macOS command line developer tools and the [native Cadet build](../README.md#reproduce-on-apple-silicon).

```sh
./native/build.sh
python3 net/pair.py stud1.local --portable --cpus 10 --peer-cpus 36 \
  --system --pause --drop --drawterm "$HOME/srcs/drawterm/drawterm"
```

For two local guests, omit `stud1.local --portable`. The display stays on this Mac in either case. The [pair test](PAIR.md) uses temporary Spaces and its own sponsor ledgers. Keep the Drawterm window at its starting size during this test.

1. The receiver spends its last dispatch tick. The recovery reserve pays for the REPL to restore dispatch credit. The screen shows the number of reserve ticks charged.
2. The receiving application spends its entire first millisecond. Both machines continue to run clerks. Squares light up together for each machine after its REPL checks one result of 42 on every CPU. A lit square records a completed job. It stays lit when that CPU goes idle. The idle measurement is the time all CPUs spent in untimed waits together. Timed waits are cumulative since boot.
3. While paused, press Return **in the launching terminal** to fund the application. Watch the two replies arrive. A separate third packet is deliberately lost before guest delivery. The caller never learns the cause of that silence.
4. When both ledgers settle, the monitor reads the complete screen back from Drawterm and compares it with the submitted bytes. The window closes after two seconds. Open [the last frame](../build/net/pair.png) to inspect it again.

## Who draws?

```text
Keel guest  →  UART  →  Fennel receipts  ─┐
                                          ├→  pair.py  →  local 9P  →  Drawterm
Keel guest  →  UART  →  Fennel via SSH  ─┘
```

This first client is a **hosted observer**. The Mac pays for graphics. No new guest timer, packet, kernel interface or CPU grant is needed. The existing [Fennel test](pair.fnl) supplies observations. The [monitor](monitor.m) uses Cocoa fonts and draws into offscreen pixels. The [9P client](drawterm.py) runs on the sending Mac and passes a private socket pair to Drawterm's standard input and output. It opens `/dev/draw/new` to learn the screen format and client number, then `/dev/draw/<number>/data`. It sends changed strips with the libdraw `y` command, flushes with `v` and reads back with `r`. A worker handles updates so a redraw cannot hold up the refill command. The guests never receive Drawterm's descriptors or namespace.

## What to reuse from the other systems

| System | Screen connection | Playback |
|---|---|---|
| 9front on Apple Virtualization | 9front's `devvsock` is the guest driver. Its `vzcons` program dials `vsock!2!9004`. The 9vz launcher passes the stream to `drawterm -0`, which uses the Plan 9 remote CPU startup protocol and serves 9P. | With `9vz -audio`, the guest's `audiovz` driver exposes `/dev/audio` on a separate VirtIO sound device routed to the Mac. |
| Native Active Oberon | A private socket pair connects a 9P client to `drawterm -D`. This path skips the Plan 9 shell handshake. | `DarwinSound` uses AudioQueue on macOS. The Cocoa Drawterm build has `AUDIO=none`. |
| Cadet today | The hosted monitor uses the second path. The guest's existing VirtIO NIC carries test traffic between the two guests. | No Keel audio driver yet. |

Implementation references in the sibling checkouts are `9vz/console.go`, `9vz/main.go`, `drawterm/cpu.c`, `drawterm/kern/devdraw.c`, `oberon/scripts/probe-drawterm-9p.py` and `oberon/README-native-desktop.md`.

## How could an actor draw?

A useful first guest API would bind one drawable surface into an actor's namespace. A sponsored EL0 display service could accept a bounded rectangle and pixels, coalesce damage and wait on notifications when idle. The host would keep its private 9P session and translate only commands for that surface. A client could hold drawing rights without seeing the host's files, keyboard or clipboard. Input and audio would require separate bindings.

**9front already has vsock.** Both `devvsock` and `audiovz` appear in this machine's `9vz.bin`. In `9vz/main.go`, Apple Virtualization supplies the VirtIO socket device. The listener in `9vz/console.go` accepts connections on port 9004. In a Keel port to that backend, I would use a vsock actor and keep the shell-free `-D` session protocol.

Keel's current network tests use QEMU with HVF or TCG. This installation lists `virtio-serial-pci` and `virtserialport` and has no vsock device in `qemu-system-aarch64 -device help`. A dedicated VirtIO serial port is a candidate for the same guest display stream on this backend. The REPL should keep its own UART so a blocked display cannot strand recovery.

For sound, QEMU lists `virtio-sound-pci` and the CoreAudio and WAV backends. A separate output actor could start with bounded PCM buffers and verify a known waveform through WAV output. Keel would still handle only generic mappings, notifications and CPU grants. These guest device paths remain proposals.
