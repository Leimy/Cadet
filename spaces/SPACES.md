# Why work in a Space?

Imagine a repair shop. A customer asks for a quote for seven hours of work. The shop keeps an hourly rate, a clerk prepares the quote and someone else can change the rate. The clerk might be offline for a day.

Three decisions matter. **Which prices did the clerk see? Which of their changes should the shop accept? Who pays to keep a quote up to date?** Cadet lets you make those decisions separately.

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

The first two commands tell you which books exist and where Cadet keeps this one. The next two write into it. You should now see both records in `show` and the number 6 from `get`.

**There is no global current Space.** You just selected one by giving its name to a command. A worker can also select one through a local name, as we'll do next.

This session runs in one Mac process. Your practice files are under `build/spaces/fresh.…/`. To keep working in the same place on subsequent launches, use `./spaces/repl.sh` without flags. That opens `.cadet/` and creates `main` if needed. Each Space has its own `space.log`, the journal of changes Cadet uses to reconstruct the records. No VM or network service is required. The [TCP experiment](README.md) shows how other processes follow a Space over a connection.

## Give the clerk a private workbench

```fennel
(cadet.fork :main :quote)
(cadet.bind :clerk :work :quote)
(cadet.bindings :clerk)
(cadet.bindings :user)
```

A **fork** creates a new Space with its own journal, starting with the records in its parent. Both can change from here on. The fork keeps a copy of its starting point in a file called `origin`. You can even fork a fork.

An **actor** is a worker. Its **namespace** is its own list of local names and what they mean. A **binding** adds or changes one entry on that list. Cadet gives the actor `user` a binding when you start the REPL. You just gave `clerk` a different one.

```text
user  calls it work ───► main    units 7   rate 6
                           │
                           └── fork at cursor 2
clerk calls it work ───► quote   units 7   rate 6
```

The clerk can now use a function that knows nothing about the shop's choice of Space. The argument `s` is the view Cadet passes in when it resolves `work`.

```fennel
(fn prepare [s]
  (s.put :total (* (s.get :units) (s.get :rate)))
  (s.put :note :call-customer))
(cadet.run :clerk :work prepare)
(cadet.show :quote)
(cadet.show :main)
(cadet.reads :quote :total)
```

Only the clerk's copy has a total of 42 and a reminder to call the customer. Cadet also recorded the versions of `units` and `rate` read before writing `total`. The clerk didn't have to declare the dependencies.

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

| Saved in each Space | Local to this running session |
|---|---|
| Records, versions and deletion markers | Actors and their bindings |
| Fork ancestry and starting records | Ordinary functions you typed at the prompt |
| Formula source, last result and its input versions | Sponsor grants, remaining credit and attempt counts |

Reopening a Space can serve a still-current result immediately. A changed input without a matching result leaves work pending, even after compaction or a restart. Inspect the source with `cadet.formula` and grant fresh credit to run it again.

This is a hosted experiment. The Mac runs the computation synchronously. The meter counts Lua instructions in the function and its read operations. The host still pays for compilation, scheduling and disk writes. Sponsor names are labels supplied by a trusted REPL user. The [Keel kernel](../CADET.md) has separate CPU accounting in timer ticks. Connecting these grants to that scheduler remains future work.

See the [command reference](REPL.md#command-reference) for limits and the [formula tests](formulas.fnl) for a computation that deliberately loops until its grant expires.
