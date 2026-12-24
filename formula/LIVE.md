# Send a fork calculation to a running Keel guest

To have the guest request its program from storage and recover the result after reboot, see [Boot twice, compute once](../storage/README.md).

This guide uses the fixed four-CPU Lua guest opened by `(c.connect :hvf)`. The [clerk guest](../LOADER.md) and [live desktop](../display/README.md) have separate launchers and support [4–36 CPUs](../README.md#choose-a-cpu-count).

The Mac owns the Space and its journal. The Lua guest runs a Fennel calculation against a snapshot of the fork's inputs. You get a ticket immediately, can keep editing, and choose when to collect the answer. Only the fork can receive the result. Merging into its parent is a separate operation.

## Start once

From Keel with the [toolchain](../README.md#reproduce-on-apple-silicon) and QEMU installed, build the live image once. Rebuild after changing the guest code. You can change the Fennel function between submissions without rebuilding.

```sh
./formula/build.sh
./spaces/repl.sh --fresh
```

The following example starts empty. To work on saved data use `./spaces/repl.sh`, inspect `(cadet.spaces)`, and choose a new fork name. Skip the two setup writes if you already have a rate and units.

```fennel
(cadet.put :main :units 7)
(cadet.put :main :rate 6)
(cadet.fork :main :trip)
(cadet.connect :hvf)
```

Use `:tcg` instead of `:hvf` for emulation. The reply includes the process ID, four CPUs and the guest counter frequency. Leave this guest connected for the next three jobs.

## A reply can be correct and already obsolete

```fennel
(local price "(fn [s] (* (s.get :units) (s.get :rate)))")
(cadet.submit :trip :total :billing 50 price)
(cadet.put :trip :rate 8)
(cadet.collect)
```

The first submission snapshots 7 and 6. The next write succeeds before you collect the reply. Even if the guest has already finished, the old answer is now `stale`. Nothing gets written by collection. Try again.

```fennel
(cadet.submit :trip :total :billing 50 price)
(cadet.collect)
(cadet.inputs :trip :total)
(cadet.history :trip :total)
(cadet.show :main)
```

The second job stores 56 in `trip`. The parent still has rate 6. The input list tells you which versions produced 56. History tells you what was written under that name. A rejected reply creates no history entry.

## Run a different function in the same boot

```fennel
(cadet.define :trip :double "(fn [s] (* 2 (s.get :units)))")
(cadet.submit :trip :double :reports 50)
(cadet.collect)
(cadet.inputs :trip :double)
(cadet.disconnect)
```

The third job uses the saved source, gets 14 and records only the units and the function version. A formula owns this result, so it follows the usual `managed` merge rules. The earlier inline calculation wrote an ordinary result eligible for selective merge. Inspect `(cadet.diff :trip)` before deciding what to publish.

## What crosses the boundary?

1. The [REPL](../spaces/guest.lua) compiles trusted Fennel on the Mac and sends stripped Lua 5.4 bytecode, two integers, a ticket and a grant over a private serial connection. The source may be supplied inline or read from a saved definition. The Mac retains the input, output and definition versions.
2. CPU 1 receives the request. CPU 2 accepts a bounded grant. CPU 0 runs the [worker](live-worker.c) under Keel's timer and accounts in ticks using the [Credit book](../budget/credit.adb). CPU 3 sends the result, actual read set and accounting back.
3. A [host reader](../spaces/guest-repl.c) buffers the reply and pauses idle virtual CPUs. Only `collect` can append a result. It rechecks the output, formula and inputs actually read, including their tracked dependencies. A later merge independently checks the parent. The guest never opens a journal.

## Limits and recovery

- One outstanding request per REPL. The view supplies integer `units` and `rate`. The function can read either or both and must return an integer. The compiled chunk must fit 448 bytes. Use trusted local code only.
- The sponsor is a label chosen by the trusted caller. Each request has its own 1–250 ms grant. `spent` and `returned` are virtual-counter ticks. Divide by `frequency` for seconds. The hosted `cadet.fund` instruction balance is independent.
- `stored` is the only successful publication. For `stale`, inspect the fork and submit again. For `full`, compact before resubmitting. For `failed`, check the function and its inputs. For `exhausted`, the live request ends without a write. A new submission starts over. The separate [refueling fixture](README.md) exercises resuming an interrupted instruction.
- Explicit dispatch leaves existing ordinary values in place until a successful write. Automatic hosted recomputation is a separate option. Closing the REPL or disconnecting discards outstanding work. A lost connection requires a fresh connection and submission.

Run the [integration tests](live.fnl) in disposable Spaces after building.

```sh
CADET_ACCEL=tcg ./spaces/repl.sh --fresh formula/live.fnl
CADET_ACCEL=hvf ./spaces/repl.sh --fresh formula/live.fnl
```
