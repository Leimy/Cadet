# Run Keel tests in Fennel

Run `./fnl` from the checkout root on macOS. The first launch uses [policy/host.sh](../policy/host.sh) to get the pinned Lua and Fennel tools if missing. Apple command line tools compile a private runner into `build/policy`. The runner is for trusted checkout scripts. It has normal host access and never ships in the guest.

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
