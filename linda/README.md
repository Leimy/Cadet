# Who packs the next order?

Two workers pack widgets. Customers order 25 for the east depot and 10 for the west. Leave two pick tickets in a Space. Neither customer has to find a worker, and neither worker has to know who placed the orders.

From a [source checkout](../README.md#reproduce-on-apple-silicon), run `./policy/host.sh` once, then try this on the Mac. It uses a fresh practice collection.

```sh
./spaces/repl.sh --fresh linda/packing.fnl
```

Both workers read the same carton size. Each takes a ticket and leaves a result. The dispatcher waits for both results. Either worker can take either job. The total is **35 widgets in four cartons**. These sample orders are independent of the [inventory experiment](../warehouse/README.md).

## Try a single ticket

Run `./spaces/repl.sh --fresh` and type these forms.

```fennel
(global linda (require :linda.tuples))
(global t (linda.open c :main))
(t.out [:pick :east 35])
(t.rd  [:pick t.any t.int])
(t.in  [:pick t.any t.int])
(t.inp [:pick t.any t.int])
```

- `out` leaves a tuple, an ordered group of values. Post the same ticket twice and you get two separate copies.
- `rd` reads a match and leaves it there. The first field must be `:pick`, the second can be anything and the third must be an integer.
- `in` takes one match. Like `rd`, it returns `["pick" "east" 35]`. It also removes that copy.
- `inp` and `rdp` return `nil` immediately on a miss. Inside `t.run`, `in` and `rd` suspend the calling coroutine on a miss. Outside a run, a blocking miss gives an error.

Try `(c.show :main)` before and after `in`. Each tuple has its own record. You select a ticket by **what it says**, without knowing its key. Look at the two requests in [packing.fnl](packing.fnl).

```fennel
(local [_ _ capacity] (t.rd [:carton :widgets t.int]))
(local [_ depot units] (t.in [:pick t.any t.int]))
```

Every packer needs the carton size. Only one packer should act on a particular ticket.

## What if two guests have a copy?

**Taking something from a fork only changes that fork.** The workers need the Station's agreement before acting on shared work. Try [the guest check](check-station.fnl) with QEMU and the [build tools](../README.md#reproduce-on-apple-silicon). The Station and two desktop guests are temporary and local.

```sh
./display/live-build.sh
./spaces/repl.sh --build
./fnl linda/check-station.fnl
```

Both desktops fork the Station at the same revision and see the same 35-widget ticket. On each fresh fork the worker asks for a claim.

```fennel
(c.fork :shared :try)
(local t (linda.open c :try))
(local (ticket status) (t.claim [:pick t.any t.int]))
```

The check submits A's removal first, then B's deliberately stale proposal. A sees `stored 2`, packs the order and publishes the result. B sees `already` and gets no ticket. That status only says the parent already reflects the removal. It doesn't establish who did it. After a Station reboot, a fresh connection sees the result and no pick ticket.

Use `claim` for a one-shot removal. It can strand work if the caller dies. **Choose `reserve` before work begins when another worker may need to take over.** An earlier deletion cannot be recovered by switching APIs later.

## Recover a pick ticket

Rebuild the Station and client from this checkout using the commands above. Run the [crash and handoff test](check-recovery.fnl) with temporary local guests.

```sh
./fnl linda/check-recovery.fnl
```

One ticket changes in place. Its revision identifies the worker's attempt.

| Revision in the test | What happened | What the Station remembers |
|---|---|---|
| 1 | An order arrives | Pick 35 for the east depot |
| 2 | Sol reserves it and the desktop guest dies | Sol holds the original order |
| 3 | After a Station restart, the supervisor gives the job to Nia | Nia holds the same order. Sol's revision 2 is stale. |
| 4 | Nia publishes four cartons. The UDP reply is lost. | The result and its receipt survive a second Station reboot. |

Here are the calls from the example, starting with one pick ticket on a connected Station. Use the same Space handle for these steps. In the test, separate Fennel sessions open it on each desktop.

```fennel
(global linda (require :linda.tuples))
(global s (linda.open c :shared))
(global sol (s.reserve [:pick s.any s.int] :sol))
(s.jobs)
```

The supervisor can find the key and current holder with `jobs` even if Sol's guest is gone. For the first ticket on the test Station, the key is `:tuple-1`. The supervisor explicitly moves the observed revision. There is no timeout.

```fennel
(global observed (s.inspect :tuple-1))
(global nia (s.handoff observed :nia))
(s.finish sol [:packed :east 35 9])
(s.finish nia [:packed :east 35 4])
(s.inspect :tuple-1)
```

Keep the original handle with each computation. Sol gets `nil` and `stale`. If Sol finishes before the handoff, the handoff gets `closed` and Sol's result stands. The Station also refuses an ordinary merge over a managed ticket. Even handing the job back to Sol gives it a new revision.

A successful operation returns a handle and `stored`. A retry of the same request while its receipt is current returns `duplicate` and the original revision. A different result on the same completed attempt returns `conflict`. After losing a completion reply, reconnect and retry with the **original** handle and result. After an uncertain reservation, inspect the existing jobs before requesting another. A new wildcard search could pick a different order.

Worker names use 1–24 lowercase letters or digits, excluding `none`. The `:working` tag leaves 231 encoded characters for the original order. Completion replaces that order with the result. The finished record remains readable and cannot be reclaimed or edited by this protocol.

**One accepted publication per ticket.** Both workers may do the calculation. These trusted owner sessions simulate the supervisor and workers. Names label attempts and do not authenticate independent principals. A disconnected worker may continue packing physical boxes. A real shipping service would also have to check the ticket and reject duplicate dispatch. For offline sales, [allocate rights before disconnecting](../warehouse/README.md). See [verification](../VERIFICATION.md#recoverable-pick-tickets).

## Scope and checks

[The library](tuples.fnl) implements a subset of [Linda's tuple operations](https://lindaspaces.com/book/chap3.html). There is no process-generating `eval`. It scans a small Space and matches fixed-length vectors of integers and word tokens with optional hyphens within Cadet's 240-character encoded value limit. Reserve keys of the form `tuple-1` for the library. Match order is unspecified. Use `(c.compact :main)` if the practice journal's eight-event tail fills.

The wait queue belongs to one open handle in one hosted Fennel process. If all tasks are waiting, the run reports a missing producer. In the guest test, matching and packing still run in hosted Fennel. Guest storage and network actors handle the forks, UDP and the authoritative commit. Keel has no tuple operations.

Run `./spaces/repl.sh --fresh linda/check.fnl` for duplicate tickets, type matching, compaction, competing waiters and stale claims. The [Station revision checks](../net/space_guard.ads), [TLA+ model](../net/model/Shared.tla) and [Lean theorem](../net/model/Shared.lean) address stale writes to a serialized parent. They do not prove the Fennel scheduler, matching or completion of a packing job.
