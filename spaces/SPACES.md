# Why work in a Space?

Imagine a repair shop. A customer asks for a quote for seven hours of work. The shop keeps an hourly rate, a clerk prepares the quote and someone else can change the rate. The clerk might be offline for a day.

Three decisions matter. **Which prices did the clerk see? Which of their changes should the shop accept? Who pays to keep a quote up to date?** Cadet lets you make those decisions separately.

**Keep working through disconnection.** A clerk can prepare a quote on a train without locking the shop's prices for the journey. The price of that freedom comes due at merge. [What can the shop promise while you're offline?](OFFLINE.md)

A **Space** is a named place where programs leave information for one another. In this example `main` is the shop's shared book. Inside it, `units` and `rate` are names for records. Each write gives a record a version. The clerk can come back tomorrow and read what the shop left there, even if the program that wrote it has exited.

A Space can also hold a calculation and the evidence behind its last answer. That makes it possible to tell the difference between a quote someone prepared once and a total you want Cadet to keep current.

## Choose a Space

From the Keel directory on your Mac, start with an empty practice book. On a fresh checkout, run `./policy/host.sh` once first.

```sh
./spaces/repl.sh --fresh
```

Type these expressions at the `>>` prompt. In Fennel, `:main` is a short way to write the string `"main"`.

```fennel
(cadet.spaces)
(cadet.where :main)
(cadet.put :main :units 7)
(cadet.put :main :rate 6)
(cadet.show :main)
(cadet.get :main :rate)
```

The first command lists `main` and `ns_user`. The latter stores your local names. The second command shows where Cadet keeps `main`. The next two write into it. You should now see both records in `show` and the number 6 from `get`.

**There is no global current Space.** You just selected one by giving its name to a command. A worker can also select one through a local name, as we'll do next.

This session runs in one Mac process. Your practice files are under `build/spaces/fresh.…/`. To keep working in the same place on subsequent launches, use `./spaces/repl.sh` without flags. That opens `.cadet/` and creates `main` if needed. Each Space has its own `space.log`, the journal of changes Cadet uses to reconstruct the records. No VM or network service is required. The [TCP experiment](README.md) shows how other processes follow a Space over a connection.

## Give the clerk a private workbench

A **fork** creates a new Space with its own journal. We'll fork `main` to make `quote`. They start with the same records. After that, each can change independently. The fork keeps its starting point in a file called `origin`. You can even fork a fork.

An **actor** is a worker. Its **namespace** is itself a Space. A binding gives the worker a local name for a Space or a limited capability. Think of a **binding** like mounting a filesystem at a path. Two actors can both use a name like `work` and reach different places. Rebinding changes where the next call goes. It moves no records.

On first use Cadet binds `user`'s `work` to `main` and saves that choice in `ns_user`. Read the second line below as “when the clerk asks for work, give the clerk my quote Space.” You can still inspect that very same Space by its name, `quote`. This is private working data in the sense that edits stay off the shop's books until you merge them. Anyone in this trusted REPL can name either Space.

```fennel
(cadet.fork :main :quote)
(cadet.bind :clerk :work :quote)
(cadet.bindings :clerk)
(cadet.bindings :user)
```

```text
user  calls it work ───► main    units 7   rate 6
                           │
                           └── fork at cursor 2
clerk calls it work ───► quote   units 7   rate 6
```

Try `(cadet.resolve :clerk :work)`. It shows the actual Space name, `quote`, and where the Space lives. The prompt also has a `ledger` binding. It selects the service that keeps CPU accounts. [See the naming conventions](REPL.md#what-are-the-real-names) or [give the clerk permission to spend](../BUDGETS.md#give-a-clerk-spending-rights).

## What does run actually call?

In `(cadet.run :clerk :work prepare)`, Cadet looks up the slot `work` in the clerk's namespace. It finds the binding to `quote`, makes a view of that Space and calls `prepare` on the clerk's coroutine. The function receives the view as its first argument `s`. A call to `s.put` writes directly into `quote`. The REPL waits for the function to return and prints its return value.

```fennel
(fn prepare [s]
  (s.put :total (* (s.get :units) (s.get :rate)))
  (s.put :note :call-customer))
(cadet.run :clerk :work prepare)
(cadet.show :quote)
(cadet.show :main)
```

Only `quote` has 42 and the reminder. The function's last expression wrote `call-customer`, so that's what `run` returned. Try a function that takes two more arguments. Cadet passes them along in order after the view.

```fennel
(fn price [s key hours] (* (s.get key) hours))
(cadet.run :clerk :work price :rate 7)
(cadet.run :user :work price :rate 7)
```

Both return 42 because the two rates are still equal. You can also pass a record such as `{:hours 7 :key :rate}` if named fields suit the job. Only reads through the Space are versioned. Passing a number as an argument doesn't tell Cadet where you got it.

## Which inputs produced this value?

`get` asks “what is here?” **`reads` asks “when this output was written, what had the job read?”** Start with the output and look backwards. Calling `reads` on `rate` won't list the jobs that used the rate.

```fennel
(cadet.get :quote :rate)
(cadet.reads :quote :rate)
(cadet.reads :quote :total)
```

| Answer | How to read it |
|---|---|
| `6` | The value of the rate. |
| `{}` | This fresh session recorded a direct write of the rate with no tracked inputs. |
| `{:rate "1-2" :units "1-1"}` | The job that wrote 42 read rate at generation 1, cursor 2, and units at generation 1, cursor 1. |

If you see **`nil`** instead of `{}`, Cadet has no saved read information. For instance, a rate written before tracking was introduced still has a value and a version. A fork inherits that old record. A new calculation can read it and save its version with the new total. That's how a rate can have unknown history while a quote based on it has a precise history.

Cadet saves the reads accumulated up to each write in a job. Even the reminder in this example carries the earlier price inputs. A separate job starts with a fresh list.

For a clearer spelling, try `(cadet.inputs :quote :total)`. It means exactly the same thing as `reads`. To ask “how has this value changed over time?” use `(cadet.history :quote :total)`. History starts at the most recent snapshot and shows subsequent changes. Compaction discards older events.

## Publish just the answer

```fennel
(cadet.compact :main)
(cadet.diff :quote)
(cadet.merge :quote [:total])
(cadet.show :main)
(cadet.show :quote)
```

**Merge goes from the named fork to its immediate parent.** The brackets select records. The shop gets 42 and the private reminder stays with the clerk. The fork still exists.

Why was this safe after compaction? Compaction replaces old events with a snapshot and leaves room for new writes. Unchanged records keep their versions. Cadet compares the fork's saved starting point with the two current Spaces, so the parent can discard old events without erasing the evidence the clerk needs.

The shop can also withdraw a record. A deletion leaves a marker. An old fork cannot silently put back a record the shop deleted or overwrite a replacement with the same spelling. The [disconnected replica experiment](COMPACTION.md) follows a reader through that situation.

## Catch a quote that went stale

Continue at the same prompt. Give the clerk a new fork, rerun the exact same function, then change the shop's rate before approving the result.

```fennel
(cadet.fork :main :later)
(cadet.bind :clerk :work :later)
(cadet.run :clerk :work prepare)
(cadet.put :main :rate 8)
(cadet.compact :main)
(cadet.diff :later)
(cadet.merge :later [:total])
```

The merge returns `{:total "stale"}`. Nobody edited the shop's total during this job. **Changing an input was enough.** The preview shows which version of `rate` the clerk saw. A rejected merge leaves the clerk's work available for inspection. To prepare a new quote, fork the current parent and rebind the clerk again.

The shop still has the previously approved 42. That's a reasonable historical quote. It's a poor answer to “what would seven hours cost today?”

## Make the total follow the rate

Continue in the same session. This time save a function in the Space itself. The quotes around the function tell Fennel to pass its source text to Cadet. The function reads through `s.get` and returns the value Cadet should publish.

```fennel
(cadet.define :main :total "(fn [s] (* (s.get :units) (s.get :rate)))")
(cadet.formula :main :total)
(cadet.fund :main :total :billing 5000)
(cadet.get :main :total)
(cadet.put :main :rate 9)
(cadet.get :main :total)
(cadet.reads :main :total)
(cadet.formula :main :total)
```

The new definition starts **unfunded**. The shop's billing service grants 5,000 Lua instructions to this version of this formula in `main`. Funding runs the pending calculation, giving 56. Changing the rate to 9 automatically gives 63. The last command shows the source, sponsor, two runs, instructions spent and balance left. The extra `_fn-total` entry in the reads identifies the exact function version that produced the answer.

The person who changes the price might have no idea how many calculations depend on it. Making them pay for every calculation would let the shop spend their allowance by installing more formulas. Here, **the party that wants a continuously updated answer pays for it**. Writing an unrelated note consumes none of the formula's allowance.

**Prefer a reviewed answer?** The source build also supports `:manual` as a fourth argument to `cadet.define`. In that mode funding waits for `cadet.recompute`. You can inspect the old answer while it is stale and publish the new one after its inputs match the parent. The read set includes `_calc-total` for the function version. [Try a manual function in a document](../mac/README.md#save-your-own-calculation). The rest of this example uses the automatic mode.

## Try to spend the shop's money from a fork

```fennel
(cadet.fork :main :estimate)
(cadet.put :estimate :rate 10)
(cadet.formula :estimate :total)
(cadet.fund :estimate :total :clerk 1)
(cadet.show :estimate)
(cadet.fund :estimate :total :clerk 4999)
(cadet.get :estimate :total)
(cadet.formula :main :total)
```

The fork copied the function and the old answer, but received zero credit. One instruction runs out before it can compute 70. The new rate stays committed. `show` omits the pending total, and `get` would raise an error. You can still see the old 63 explicitly as `last` in the formula report. Adding credit reruns the function from the beginning. The shop's balance never moved.

To adopt the proposed rate, merge the **input**. Each Space manages its own function and pays for its own result.

```fennel
(cadet.merge :estimate [:total])
(cadet.merge :estimate [:rate])
(cadet.get :main :total)
```

The first result is `managed`. The second installs 10 and wakes the shop's own calculation. The shop now sees 70. Press Ctrl-D to exit.

## What survives a restart?

This table assumes you reopen the same collection. The [live drawing desktop](../display/README.md#reopen-a-saved-clock) reopens the guest volumes `.cadet-live/spaces.raw` and `.cadet-live/sponsors.raw`. Its program Spaces, compiled images, namespaces, surface names and sponsor accounts survive closing Drawterm. Each guest boot starts new executions and empty `:station` and `:outputs` Spaces.

| Saved in each Space | Local to this running session |
|---|---|
| Actor namespaces and their bindings | Running coroutines and guest connections |
| Records, versions and deletion markers | Ordinary functions you typed at the prompt |
| Fork ancestry and starting records | Hosted formula grants, remaining instructions and attempt counts |
| Formula source, last result and its input versions | Compiled formula functions |

To give a second clerk the same local names, [fork the namespace](REPL.md#fork-a-namespace). To give the clerk an independent copy of the quote, fork the quote and change the new clerk's `work` binding. The [native example](../LOADER.md#restart-with-two-workers) uses both steps and keeps its sponsor balance separately in SQLite.

Reopening a Space can serve a still-current result immediately. A changed input without a matching result leaves work pending, even after compaction or a restart. Inspect the source with `cadet.formula` and grant fresh credit to run it again.

This is a hosted experiment. The Mac runs the computation synchronously. The meter counts Lua instructions in the function and its read operations. The host still pays for compilation, scheduling and disk writes. Sponsor names are labels supplied by a trusted REPL user. The [four-CPU Keel experiment](../formula/README.md) takes this formula into a guest where a real timer can interrupt it and the writer can continue independently.

Try [sending a formula to the fixed four-CPU Lua guest](../formula/LIVE.md) or [running a drawing program on the live SPARK desktop](../display/README.md#run-your-own-program). See the [command reference](REPL.md#command-reference) for limits and the [formula tests](formulas.fnl) for a computation that deliberately loops until its grant expires.
