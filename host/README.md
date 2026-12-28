# Run Keel tests in Fennel

Run `./fnl` from the checkout root on macOS. The first launch uses [policy/host.sh](../policy/host.sh) to get the pinned Lua and Fennel tools if missing. Apple command line tools compile a private runner into `build/policy`. The runner has normal host access. Use it for trusted scripts. The [Mac app](../mac/build.sh) packages a host-only build without the checkout crash-injection method for its [Mandelbrot launcher](../mac/farm.inc). The guest coordinator runs separately with a limited Lua runtime.

```sh
./fnl host/check.fnl
./native/build.sh --initial
./fnl native/initial/run.fnl tcg --check
./fnl native/initial/run.fnl tcg --parallel --cpus 6
```

The first command needs no VM. The other commands need the [cross toolchain](../README.md#reproduce-on-apple-silicon) and QEMU. Use `hvf` for hardware virtualization on Apple silicon. Use `tcg` for emulation with independent exception trace checks. Each experiment's README lists its build and supported options.

After building the corresponding images, run all the accounting and dispatch probes with

```sh
for suite in budget coalesce delivery duplex forkjoin inversion mux passive pipeline quorum recovery refuel relay tail; do
  ./fnl "$suite/check.fnl" tcg || break
done
```

[probe.fnl](probe.fnl) runs commands with argument vectors and monotonic deadlines, matches disassembly symbols to exception returns and computes paired measurements. [suite.fnl](suite.fnl) reads guest counters and alternates launch order. [steps.fnl](steps.fnl) compares instruction paths in single-instruction mode for pipeline, fork/join and quorum. [runner.m](runner.m) exposes macOS process, timing and JSON facilities to the pinned interpreter. The guest, kernel proof obligations and guest CPU accounting are independent of the host test language.

The [storage tests](../sql/README.md) use disposable directories. The REPL sends a marker at a transaction boundary so the harness can terminate its own QEMU descendant and check the disk in a new process. The host uses the macOS SQLite CLI to inspect offline copies. The [timeline and outage reports](../LOADER.md) accept a saved sponsors.sqlite path and write standalone HTML to standard output.

## Which process runs my test?

`./fnl` runs trusted Fennel on macOS. It can start a guest, drive its Fennel prompt, inspect receipts, and compare the pictures Drawterm actually displayed with the guest frames. The simulated actor and its sponsor still run inside the guest. The Mac app and Drawterm share [the Lua controller](../mac/live.lua). The standalone runner exposes processes, clocks, streams and sockets to Fennel through [runner.m](runner.m), [child.inc](child.inc) and [io.inc](io.inc).

After [building the desktop and REPL](../display/README.md#build-and-check), try these independently on disposable data.

| Command | What it checks |
|---|---|
| `./fnl display/check-grants.fnl hvf` | Compaction, racing recipients and a late grant after a reboot |
| `./fnl net/check-book.fnl --accel tcg` | A local Station with no service credit, a waiting packet and recovery after a guest crash |
| `./display/terminal.sh --check-live` | Animated surfaces, UDP, editing and rebuilding a clock in Drawterm |
| `./fnl display/check-reopen.fnl` | Reopening the two guest disks without a compiler and using the funding panel |

The last two need a graphical session and the Drawterm fork. The [Mac app checks](../mac/check.sh) use Apple Virtualization directly. For checkout tests, `./fnl host/check.fnl` also checks tracked files, shell entry points and the script paths used in documentation.
