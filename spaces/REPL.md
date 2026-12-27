# Cadet on your Mac

[Try two saved desktops and one shared parent](../display/README.md#work-offline-with-a-station-space). `--live --desk NAME --station HOST` mounts the resident owner's `:shared` Space. Fund the four network actors in each online boot before using `c.info`, `c.show`, `c.get` or `c.fork` there. These commands use guest UDP port 7002. Edit the local fork with `c.put` and `c.remove`, then reconnect for `c.diff` and `c.merge`. The guest's `:station` directory still describes its local services.

[Create, fund and reopen a native actor](../REVIEW.md#create-an-actor-and-give-it-something-to-do) to see which commands run here and which run in Keel.

New to Spaces? [Why work in a Space?](SPACES.md) starts with an empty Space and a shop preparing a quote. It explains how to choose where work happens, what a fork buys you and who pays to keep a calculation current.

The hosted edition lets you try Spaces, run Fennel functions and merge work without booting a virtual machine. You type an expression, Fennel evaluates it, prints the result and waits for the next expression. That's the read–eval–print loop, or REPL.

**Start with the demo.** From the Keel directory in Terminal, run `./policy/host.sh` once to build Lua and Fennel. Then run

```sh
./spaces/repl.sh --demo
```

The demo starts in a new directory each time. It leaves your saved Spaces alone. When you see `>>`, type Fennel expressions there. Press Ctrl-D to exit. The `..` prompt means the REPL is waiting for the rest of an expression, often a closing parenthesis.

**Which prompt is this?** `./spaces/repl.sh` opens saved Spaces in `.cadet/`. [The live desktop](../display/README.md#run-a-clock-and-a-simulation) starts with `./display/terminal.sh --live`, opens `.cadet-live/` and **already has a guest**. Try `(c.display)` there. The prompt itself runs on the Mac in both cases. You can [send UDP from Drawterm](../display/README.md#send-udp-from-drawterm) directly. The plain REPL offers `(c.connect :hvf :network)` for a headless server and `(c.connect :hvf :native)` for the [clerk and network guest](../LOADER.md). See [all launch options](#where-is-my-space).

## What can I see?

At the prompt you are `:user`, the collection owner. **Start with `(c.station)`.** This is your Space Station, a description of the services you can use. The prompt makes `c` an alias for `cadet`. In a Fennel file, add `(local c cadet)` if you want the same shorthand.

Try these commands without starting a guest.

```fennel
(cadet.actors)
(cadet.services)
(cadet.accounts)
(cadet.capabilities)
(cadet.describe :work)
```

In the demo, expect `:user` and `:worker`. `(c.get :trial :total)` returns 42. An empty hosted collection started with `--fresh` has just `:user`. Both sessions start with two services, `:spaces` and `:ledger`. The account list starts empty. `:work` is a local slot pointing to the `:main` Space. `:ledger` initially selects the Mac ledger. `(c.show :ledger)` opens its account Space. `(c.get :ledger :pizza)` returns one visible account or `nil`. Use `(cadet.resolve :user :ledger)` for the backing path and rights.

**Where did the answer come from?** `:source "host"` means the [Mac console](discovery.lua) assembled the overview from saved bindings, connected profiles and the selected ledger. That includes the role names for SQL, disk and networking. A SQL ledger answers account requests in the guest. `(c.describe :refuel)` also explains a command when no visible resource has that name.

**The Station is itself a Space.** On the [live desktop](../display/README.md#watch-a-service-through-a-space), `(c.show :station)` reads published descriptions and `(c.show :outputs)` reads the results. Both are boot-local, versioned guest Spaces with separate read permissions. The host overview includes a copy of the current publications.

For the inputs of one guest actor, try `(c.station :simulation)`. `:source "guest"` means the running SPARK client supplied the directory. You can ask any live drawing actor, including one you start later. Use `(c.capabilities :simulation)` for its namespace bindings. A hosted callback with the same name retains only its hosted view.

**Where is the compiler?** On the live desktop, `(c.describe :compiler)` shows the service and your binding. `(c.resolve :user :compiler)` identifies its target, `:gnat`. The Mac runs GNAT. In a program Space, `:source` has a different meaning from the field in a Station reply. Try `(c.get :timepiece :source)` for the object name and `(c.text :timepiece :source)` for the Ada code. [Build and run a third actor](../display/README.md#load-a-utc-clock-without-rebooting).

### Try a worker's view

After `./sql/build.sh`, start `./spaces/repl.sh --fresh`. Open the SQL guest and choose its private ledger. `:pizza` and `:lab` are names you choose for accounts. `:first` identifies each deposit. The SQL guest supplies the `:driver` and `:sqlite` actor names.

```fennel
(cadet.sql.open :hvf)
(cadet.bind-ledger :user :sql)
(cadet.deposit :pizza 100 :first)
(cadet.deposit :lab 20 :first)
(cadet.bind :worker :work :main)
(cadet.grant-ledger :worker :pizza [:spend] 5 :sqlite)
(cadet.actors)
(cadet.services)
(cadet.accounts)
(cadet.describe :driver)
```

The worker can fund the SQLite query actor from pizza, up to **5 ms per request**. The owner can preview a saved actor's view by appending its name. The preview grants no new authority.

```fennel
(cadet.actors :worker)
(cadet.services :worker)
(cadet.accounts :worker)
(cadet.capabilities :worker)
(cadet.describe :driver :worker)
(cadet.run :worker :work (fn [_] (cadet.accounts)))
(cadet.revoke :worker :ledger)
(cadet.accounts :worker)
(cadet.sql.close)
```

| Discovery | Owner before revocation | Worker before revocation |
|---|---|---|
| Actors | `driver hub ledger sqlite user worker` | `sqlite worker` |
| Services | `ledger spaces sql` | `ledger spaces` |
| Accounts | `lab pizza` | `pizza` |
| `describe :driver` | The application block front end | `nil` |

The worker knows the payer named in its grant even if the account has never received a deposit. It cannot read the balance. After revocation its account list is empty. A supervisor with a route grant sees the permitted destination names and gets no read access through that grant.

**Names can overlap.** `describe` returns every visible meaning, including slots, services, actors, Spaces and accounts. An actor with `:source "namespace"` has saved bindings. A profile such as `:sql` supplies guest roles while attached. Neither entry proves the actor is running. Use `(cadet.sql.status)` for current CPU allowances. Closing a guest removes its roles. A saved SQL ledger binding stays selected and reports `closed` until the guest reopens. Account listing never falls back to the Mac.

Account names come from the selected ledger. The owner's `accounts` and `describe` calls can spend the guest ledger's machine allowance. A worker's view uses its saved grant without scanning the ledger. [Discovery](discovery.lua) returns descriptions without bearer tickets. Ordinary hosted callbacks can rebind their own slots to Spaces they already hold. The owner can install new bindings. Route and ledger callbacks keep their existing single-operation interfaces. The hosted Lua process and ordinary Fennel code still share a trust boundary.

## Where is my Space?

A **Space** is a named collection of records. In this example the record named `rate` holds the integer 6. A **journal** is the file that lets Cadet rebuild those records when you reopen the Space. For ordinary hosted Spaces the program reads that file into memory and appends changes as you make them. There is no separate server to start. The [ledger](../BUDGETS.md#reuse-a-deposit-name) uses SQLite. On the live desktop, `:station` and `:outputs` live in guest memory.

Try these read-only expressions in any session, one at a time.

```fennel
(cadet.spaces)
(cadet.where)
(cadet.where :main)
(cadet.info :main)
(cadet.show :main)
(cadet.get :main :rate)
```

- `spaces` lists the names you can open. `where` prints the collection directory or the files for one hosted Space. For guest Spaces such as `:outputs` it reports the source, access and lifetime.
- `info` reports the **cursor**, the number of the last accepted event, and the **generation**, which advances when Cadet compacts the log. A fork also reports its parent and the cursor and generation it started from.
- `show` returns a table of the current records. `get` returns one value, or `nil` when that name is absent.

| Terminal command from Keel | Storage and lifetime |
|---|---|
| `./spaces/repl.sh` | Opens saved Spaces under `.cadet/`. Creates `main` on first use. |
| `./display/terminal.sh` | Opens the same saved collection in Drawterm. The prompt runs on the Mac. |
| `./display/terminal.sh --live` | Boots a guest with [two private disks](../display/README.md#where-does-my-program-live) in `.cadet-live/`. The guest reads `:desktop-boot` and loads the selected programs before the prompt opens. Station and outputs start fresh. |
| `./display/terminal.sh --live --fresh` | Opens a disposable live desktop. Closing the window discards this collection. |
| `./display/terminal.sh --program display/sketch.adb` | Disposable preview with the sketch in the simulation's place. Importing the file leaves the original on disk unchanged. |
| `./spaces/repl.sh --fresh` | Starts with an empty `main` in a new directory under `build/spaces/`. Add a Fennel file name to run a script there and exit. |
| `./spaces/repl.sh --demo` | Creates an isolated example under `build/spaces/demo.XXXXXX/`. |
| `./spaces/repl.sh --archive` | Moves the whole saved collection into a new Git-ignored `.cadet-archive/session.…/.cadet` directory and prints the path. Requires the saved session to be closed. The next launch creates an empty `main`. |
| `./spaces/repl.sh program.fnl` | Runs a trusted Fennel file against saved Spaces and exits. Paths are relative to Keel or absolute. |
| `./spaces/repl.sh --check` | Runs tests in fresh directories under `build/spaces/`. |

In the hosted REPL, the persistent Space `main` lives in `.cadet/main/space.log`. A fork named `experiment` has its own `.cadet/experiment/space.log` and an `origin` file containing the parent's name and a copy of the starting records. One writer can use the persistent directory at a time. Do not edit these files by hand. Git ignores `.cadet/`, `.cadet-live/` and `build/`. To back up your data, exit the relevant window and copy its entire collection, including fork origins, hidden `.txt-*` and `.elf-*` objects and the SQLite ledger. The `--archive` option only moves `.cadet/`. On the live desktop, `(c.where :main)` and `(c.where :ns_user)` identify persistent records in the guest's `spaces.raw`. Close Drawterm and back up that disk and `sponsors.raw` together.

## Two meanings of namespace

`cadet` is the table of commands available at the prompt. A dot selects a function. For example, `(cadet.get :main :rate)` calls `get` with two arguments. In Fennel, `:main` is shorthand for the string `"main"`. Parentheses call a function, square brackets make a sequence, and braces make a table of key–value pairs. `(cadet.help)` lists commands, `(cadet.help :run)` explains one, and `,help` is the Fennel REPL's own help.

An **actor's namespace** is a saved Space. An ordinary binding maps a local name to another Space. A delegated slot can instead grant one specific operation. A **binding** says which Space a local name selects. An actor here is a named worker that runs one function at a time. In the demo, two actors use the same local name, `work`.

```text
user    / work  ──► main      units 7   rate 6   total 0
worker  / work  ──► trial     units 7   rate 6   total 42   double 84
```

Think of binding like mounting a filesystem. Each actor can mount a different Space at the same local name. In `(cadet.bind :worker :work :trial)`, `worker` is the actor, `work` is its local slot and `trial` is the actual Space. A worker write through `work` appears immediately in `(cadet.show :trial)`. Rebinding affects subsequent calls and leaves the records where they are. Try the same function in both locations.

```fennel
(cadet.bindings :user)
(cadet.bindings :worker)
(fn read-total [s] (s.get :total))
(cadet.run :user :work read-total)
(cadet.run :worker :work read-total)
```

The answers are 0 and 42. `fn` defines the function and `[s]` names its argument. Cadet passes a view of the selected Space as `s`. The function only needs the local record name. An ordinary function you type at the prompt lasts for this session. Bindings, written records and source saved with `cadet.define` survive exit when you reopen the same collection.

### What are the real names?

**Names are relative to a collection.** Run `(cadet.where)` to see which collection you opened. In that collection, `:trial` is the actual name of a Space. A different collection can also contain a Space called `:trial`. Cadet has no global registry of objects across machines.

```fennel
(cadet.namespace :worker)
(cadet.resolve :worker :work)
(cadet.resolve :user :ledger)
```

In the demo the first command returns `"ns_worker"`. The second shows the local slot `work`, the target `trial`, its directory and the version of the binding. The third shows where the prompt's deposits go. A missing slot on an existing actor returns `nil`. This is an inspection tool. Editing the returned table changes no rights.

| What you mean | How to name it |
|---|---|
| A Space | The collection and its saved name, such as `trial`. Use `(cadet.where :trial)` for the journal. |
| An actor | The actor label, such as `worker`, names its namespace Space `ns_worker`. An actor and a program Space can both be called `clerk`. |
| A binding | The actor and its local slot. We write `worker/work` in prose. In Fennel pass `:worker :work` as two arguments. |
| A version | A binding version identifies one edit to that slot. Use `cadet.info` on the target for the target Space's own cursor and generation. |
| A remote grant | The receiving ledger identifies the actor with `(cadet.endpoint :worker)`. The home ledger names a reservation by sponsor and reference. A unique ticket connects them. [Follow the exchange](../BUDGETS.md#one-job-on-another-machine). |
| A sponsor account | The ledger and a literal payer name, such as `compute`. Inspect `:path` and `:ledger` on the resolved binding. The guest account lives in the private ledger region of `sqlite.raw`. |
| A specific execution | Use a display record's boot and generation, or a native job's ledger and request ID. The actor name can outlive a run. |

By convention, `work` selects data, `program` selects code, `env` selects settings, `surface` selects a drawing destination and `ledger` selects accounting authority. On the live desktop, `user/compiler` selects the build service and a drawing actor's `input` selects its extra guest input. The APIs determine when a name is looked up. In `(cadet.get :trial :rate)`, both the Space name and key are literal. In `(cadet.deposit :compute 100 :first)`, Cadet resolves `user/ledger`. The payer `compute` and deposit ID `first` are literal strings. [Try a spend-only clerk](../BUDGETS.md#give-a-clerk-spending-rights).

### Fork a namespace

Imagine testing a second price with the same clerk. Fork the data to give the second worker a separate place to write. Fork the namespace to give it the same starting set of bindings. Then change just its `work` entry. In the demo, try

```fennel
(cadet.namespace :worker)
(cadet.show :ns_worker)
(cadet.where :ns_worker)
(cadet.fork :trial :estimate)
(cadet.put :estimate :rate 8)
(cadet.fork-actor :worker :alternate)
(cadet.bind :alternate :work :estimate)
(cadet.run :worker :work (fn [s] (s.get :rate)))
(cadet.run :alternate :work (fn [s] (s.get :rate)))
(cadet.diff :ns_alternate)
```

The two reads give 6 and 8. The namespace diff shows one change from `trial` to `estimate`. The rate belongs to the data fork and appears in `(cadet.diff :estimate)`. If both actors still pointed at `trial`, they would see each other's writes there.

`fork-actor` above is shorthand for `(cadet.fork :ns_worker :ns_alternate)`. The reserved `ns_` prefix keeps the namespace separate even if a data Space is called `worker`. A full binding points to an existing Space. Use `(cadet.history :ns_alternate :work)` to inspect retained versions. Use `(cadet.remove :ns_alternate :work)` to unbind a slot. Merging `(cadet.merge :ns_alternate [:work])` would redirect the original worker's future calls too. A conflicting edit to the parent's slot will block that merge. Leave the two workers separate for this walkthrough.

For a [restart with two native clerks](../LOADER.md#restart-with-two-workers), open the same collection twice with `./spaces/repl.sh`. Each `--demo` or `--fresh` starts a different collection. On the first launch of this version, repeat any bindings you made in an older REPL once. Those sessions never wrote their bindings to disk.

### Mount a namespace or delegate one change

Suppose you want to inspect a worker's setup. Bind the worker's namespace into your own under a local name like `staff`. Reading `work` through that mount returns a Space name. Reading `rate` from the worker's work Space is a separate operation.

Continue the demo after forking `estimate` above.

```fennel
(cadet.bind :user :staff (cadet.namespace :worker))
(cadet.run :user :staff (fn [n] (n.show)))
(cadet.run :user :staff (fn [n] (n.get :work)))
```

The second read returns `"trial"`. This is a full, live mount. You can edit the worker's bindings through it, including its choice of program. The ordinary hosted callback has access to the trusted REPL.

A dispatcher might only need to choose between two approved work destinations. Replacing a program could let a dispatcher choose code that reads private records. Give this supervisor a separate, limited slot called `desk`. Include the current destination in the list.

```fennel
(cadet.delegate :supervisor :desk :worker [:trial :estimate])
(cadet.bindings :supervisor)
(cadet.run :supervisor :desk (fn [n] (n.put :work :estimate)))
(cadet.run :user :staff (fn [n] (n.get :work)))
(cadet.run :worker :work (fn [s] (s.get :rate)))
```

The supervisor receives only `put`. Its call returns `true`. You see `"estimate"` through the mount, and the worker sees 8. An already dispatched job keeps its original target. The supervisor has no operation for reading a record, changing code or settings, deleting a binding, choosing an arbitrary Space, or spending a sponsor's credit.

Try three refusals. `pcall` catches an error and reports `false` with its reason.

```fennel
(pcall cadet.run :supervisor :desk (fn [n] (n.get :work)))
(pcall cadet.run :supervisor :desk (fn [n] (n.put :program :main)))
(pcall cadet.run :supervisor :desk (fn [n] (n.put :work :main)))
```

Return the worker to its original destination and withdraw the grant.

```fennel
(cadet.run :supervisor :desk (fn [n dest] (n.put :work dest)) :trial)
(cadet.revoke :supervisor :desk)
```

The grant survives restart and compaction. It stays with this supervisor when you fork its namespace. A merge involving a grant reports `managed`. Removing the worker's `work` binding or redirecting it outside the list blocks the supervisor from changing it back. Revoking a grant leaves the worker's last destination in place.

**Where the restriction applies.** On this slot, [the host](supervision.lua) runs a fresh copy of the function with empty globals, no captured locals, and only string, integer or boolean arguments. Cadet commits one proposed change after a successful return. A failed call or the 10,000-instruction limit leaves the journal untouched. This limit is a hosted guard independent of guest CPU billing. The REPL, the Fennel compiler and callbacks on ordinary slots remain trusted. Anyone at the prompt can still read Spaces directly. Keep untrusted code out of this shared Lua process.

For guest enforcement, [revoke a running supervisor](../LOADER.md#revoke-a-running-supervisor) on the native guest. Use `cadet.supervise` to start the proposal and `cadet.collect` to finish it. The guest keeps running after `supervise` returns. Use the linked example to revoke within the 120 ms decision interval.

### Can a binding act like an environment variable?

The actor can rely on a familiar name while the launcher decides what it means. A binding points to an entire Space. For example, bind `env` to a configuration Space and read `arch` inside it. A fork can override the setting without changing the original. Each fork starts from a snapshot. Both the binding and the settings survive a restart.

The [native clerk walkthrough](../LOADER.md) uses three bindings. `program` selects a Space with executable versions, `work` picks a data fork and `env` optionally supplies an architecture preference. Keel checks the actual machine type before running the program.

## Running a function with arguments

For an ordinary binding, `cadet.run` resolves the slot once and runs the function on the actor's coroutine. The first argument is the resolved view. Any additional arguments come next, in the order you supplied them. The caller waits and gets the function's return values. Try these equivalent ways to multiply a value.

```fennel
(fn scale [s key factor] (* (s.get key) factor))
(cadet.run :worker :work scale :total 3)
(fn scale-by [s options] (* (s.get options.key) options.factor))
(cadet.run :worker :work scale-by {:key :total :factor 3})
```

Both return 126. The extra arguments are ordinary Fennel values. A read made through `s.get` inside the job contributes a record version. A number supplied by the caller carries no such information.

## What did this write depend on?

`(cadet.get :trial :total)` returns 42. `(cadet.reads :trial :total)` looks backwards from that **write** and returns the versions of the records the job used. To understand the answer, start with the key the job wrote. Asking about `rate` describes the origin of the rate itself. It won't tell you who used that rate.

- `{:rate "1-2" :units "1-1"}` means the writer had read these versions of the rate and units.
- `{}` means tracking was active and the write had no recorded inputs, as with a new direct `cadet.put`.
- `nil` means there is no recorded input history. This can happen for a missing key or an older record saved before tracking existed. An old record can still be read and its version recorded as an input to a new calculation.

For a removed key, `reads` reports the inputs of the deletion when available. For a pending formula, it describes the last saved result. Use `cadet.formula` to check freshness.

### What changed over time?

Use `(cadet.inputs :trial :total)` to see the same dependencies as `reads`. Use `(cadet.history :trial :total)` for a timeline. In the demo the fork inherited 0 and then wrote 42. The timeline contains a snapshot entry and a change. The result's `cut` is the cursor of the initial fork snapshot or latest compaction. Compaction preserves current versions and deletion markers, but discards older events. A key already absent at the cut has no snapshot value to show. The history can show a previously computed value even when that result is now pending.

## What if the rate changes before merge?

The [demo program](demo.fnl) forked `trial` from `main`, bound the worker to it and computed 7 × 6. The parent then deleted `note` and compacted. First inspect the calculation. Then change only the parent's rate.

```fennel
(cadet.reads :trial :total)
(cadet.diff :trial)
(cadet.put :main :rate 8)
(cadet.compact :main)
(cadet.diff :trial)
(cadet.merge :trial [:total])
(cadet.get :main :total)
(cadet.get :trial :total)
```

The first expression returns `{:rate "1-2" :units "1-1"}`. These are record versions. `1-2` means the record was written in generation 1 at cursor 2. Compaction preserves unchanged versions. The first preview marks `total` ready. The second marks it stale and shows which version of `rate` the worker read and which the parent has now.

In other examples, `0-0` means a missing name, and `0-5` means the name was last deleted at cursor 5. A `*` entry denotes a read of the whole Space. A `mixed` entry means the computation used two different versions of one input, possibly through an older derived result. Cadet refuses to merge that output.

The merge returns `{:total "stale"}`. The parent still has 0, and the fork still has 42. You can inspect the fork without changing either result. Rerunning the calculation on `trial` would still use its own rate of 6.

### Recompute using the new rate

Continue in the same demo session. Make a new fork so the input is 8, then rebind just the worker.

```fennel
(cadet.fork :main :fresh)
(cadet.bind :worker :work :fresh)
(fn compute [s]
  (local total (* (s.get :units) (s.get :rate)))
  (s.put :total total)
  (s.put :double (* 2 total))
  total)
(cadet.run :worker :work compute)
(cadet.reads :fresh :total)
(cadet.diff :fresh)
(cadet.merge :fresh [:total])
(cadet.show :main)
(cadet.show :fresh)
```

The worker gets 7 and 8. `local` names the product for the duration of the function. The two `s.put` calls write 56 and 112 to the fork. The last `total` returns 56. The merge selects only `total`. The parent gets 56 and `double` stays in `fresh`. You can publish it later with `(cadet.merge :fresh [:double])`.

## Command reference

These are examples to look up individually. At the prompt, `c` and `cadet` are the same table. In a file, start with `(local c cadet)` to use the short form.

- To explore a collection, see [discovery](#discovery), [Spaces and merges](#spaces-and-merges), [actors and bindings](#actors-and-bindings) and [hosted formulas](#hosted-formulas).
- To pay for work, see [accounts and receipts](#accounts-and-receipts), [local grants](#local-grants) and [remote grants](#remote-grants).
- To run a program, see [drawing and desktop](#drawing-and-desktop), [guest connections](#guest-connections), [clerks and scheduling](#clerks-and-scheduling) and [networking](#networking).
- For guest storage and calculations, see [program disk](#program-disk), [guest SQLite](#guest-sqlite) and [staged jobs and guest formulas](#staged-jobs-and-guest-formulas).

### Discovery

| Expression | What it does |
|---|---|
| `(c.help)` | Lists the commands. Pass a command name such as `:bind` to see its example. |
| `(c.station)` | Show your overview and a suggested expression. On the live desktop, pass a running actor's name to query its guest input directory. |
| `(c.ask :clock :seconds)` | Read a guest input in a live desktop. Hidden and missing names return `nil`. |
| `(c.actors)` | Lists visible saved actors and guest roles. |
| `(c.services)` | Lists visible services. |
| `(c.accounts)` | Lists sponsor names in the selected ledger, or the payer on a delegate's grant. |
| `(c.capabilities :worker)` | Shows local slots and permitted operations. Omit the name for your own view. |
| `(c.describe :driver)` | Explains all visible uses of a name. Returns `nil` for hidden or unknown names. |

### Spaces and merges

| Expression | What it does |
|---|---|
| `(c.spaces)` | Lists all Spaces for the owner and bound Spaces for a worker. |
| `(c.new :clerk)` | Create an independent empty Space with no parent. |
| `(c.where :main)` | Prints the directory and journal path, plus the origin path for a fork. Omit the name for the storage root. |
| `(c.info :trial)` | Reports the current cursor, generation and fork point. |
| `(c.snapshot :main)` | Read the rows and cursor together. Use `:outputs` for live guest computations. |
| `(c.get :station :simulation)` | Read the current offer. Pass this record to `c.ask` to read the same execution's result. |
| `(c.show :main)` | Returns the current values. Pending automatic formula results are omitted. Manual results keep the last answer for review. |
| `(c.get :main :rate)` | Returns one value or `nil` for a missing name. Raises an error for a pending automatic formula. |
| `(c.put :main :rate 8)` | Immediately creates or replaces the value in the named Space. Explicit writes to the parent take effect without a merge. |
| `(c.remove :main :note)` | Deletes an existing record and records the deletion cursor. |
| `(c.fork :main :trial)` | Copies the current records into an independent named Space. The destination must be new. Forks can themselves be forked. |
| `(c.reads :trial :total)` | Returns the input versions saved with the current output. An empty table means no tracked reads. `nil` means no record of the inputs. |
| `(c.inputs :trial :total)` | Same as `reads`. Which inputs produced this value? |
| `(c.history :trial :total)` | What values and deletions survive in the snapshot and subsequent journal entries? |
| `(c.diff :trial)` | Compares the original parent, current parent and fork. It previews each change and identifies stale inputs. |
| `(c.merge :trial [:total :note])` | Rechecks selected names against the immediate parent and commits eligible changes separately. It leaves the fork intact. |
| `(c.compact :main)` | Replaces old events with a snapshot, keeps current versions and deletion markers, and opens room for new events. It leaves existing forks on their original bases. |

### Actors and bindings

Inside a job, `s.name` gives the bound Space name. `(s.get :rate)`, `(s.show)`, `(s.put :total 56)` and `(s.remove :note)` apply to that Space without naming it again.

| Expression | What it does |
|---|---|
| `(c.namespace :worker)` | Returns the name `ns_worker`, even before the Space exists. |
| `(c.bind :worker :work :trial)` | Creates the namespace if needed and saves the binding. Rebinding changes the next dispatch. Repeating a binding is a no-op. A full namespace journal compacts automatically on bind. |
| `(c.fork-actor :worker :alternate)` | Forks ordinary bindings. Ledger and supervisor grants stay with their owner. |
| `(c.resolve :worker :work)` | Show the binding version and target. [How names work](#what-are-the-real-names). |
| `(c.bindings :worker)` | Shows this actor's saved bindings and grants. |
| `(c.run :worker :work compute)` | Calls the function with the resolved view followed by any arguments after `compute`. Writes take effect as the function runs. |
| `(c.delegate :supervisor :desk :worker [:trial :estimate])` | Allows one supervisor slot to redirect the worker's `work` among approved Spaces. |
| `(c.router)` | Install the sample supervisor program. Select it with `(c.bind :supervisor :program :router)`. |
| `(c.supervise :supervisor :desk :estimate :ops 250)` | Run the bound supervisor on a 250 ms grant from `ops`. Collect a running request before submitting another job. |
| `(c.revoke :supervisor :desk)` | Withdraws the grant and cancels an outstanding native proposal on that slot. A completed redirect stands. |

### Hosted formulas

| Expression | What it does |
|---|---|
| `(c.define :main :total "(fn [s] (* (s.get :units) (s.get :rate)))")` | Stores Fennel source and reserves the output name. Replacing the definition retires its grant and invalidates the previous value. |
| `(c.define :prices :total "(fn [s] (* (s.get :units) (s.get :rate)))" :manual)` | Save a calculation for explicit execution. Fork the Space to try and publish results. Code stays with the Space. Funding stays in the session. |
| `(c.recompute :trial :total)` | Run a funded manual calculation once. The report includes the cost of this run in `:charged`. A failed run retains the last answer. |
| `(c.fund :main :total :billing 5000)` | Grants or adds Lua instructions for this formula in this session. Automatic formulas run pending work. Manual formulas wait for `c.recompute`. The same sponsor can top up to a balance of 1,000,000. |
| `(c.formula :main :total)` | Reports source, status, last value, sponsor, runs, spent, left and any failure reason. Omit the key to list formula names. |
| `(c.undefine :main :total)` | Deletes the calculation, its result and its grant. This frees the name for ordinary writes. |

The version of the saved function appears in `c.reads` alongside the data it used. A manual result can publish after its inputs have reached the parent. A changed definition invalidates the old result. See [a worked example](../mac/README.md#save-your-own-calculation). Use trusted code only. These grants count invocation instructions on the Mac and are independent of `c.deposit` and native CPU time.

### Accounts and receipts

| Expression | What it does |
|---|---|
| `(c.bind-ledger :user :sql)` | Select the SQL guest's ledger for the prompt. Use `:host` to return to the standalone Mac ledger or `:desktop` for Drawterm. This choice persists across restarts. |
| `(c.bookkeeper)` | Read the live [desktop guest reserve](../display/README.md#who-pays-the-bookkeeper), frequency and recovery count without running the bookkeeper. |
| `(c.snapshot :ledger :compute)` | Read one sponsor's balance and generation together. `(c.show :ledger)` lists the accounts you can read. |
| `(c.deposit :compute 100 :first 1)` | Credit 100 CPU ms once. The final number is the generation and defaults to 1. Within it, a retry returns `:duplicate` for the same amount or `:conflict` for a different amount. |
| `(c.balance :compute)` | Read the selected ledger in nanoseconds. |
| `(c.receipt :compute 100 :first 1)` | [Check a lost reply](../BUDGETS.md#did-my-deposit-go-through) using the original deposit arguments. Read `:outcome`. This requires deposit rights and never adds credit. |
| `(c.unacked :compute)` | Your pending count and first request for this sponsor. Check it with `c.receipt`. |
| `(c.ack reply)` | [Acknowledge a saved outcome](../BUDGETS.md#when-can-we-reclaim-a-receipt). You can also supply the original arguments and outcome, as in `(c.ack :compute 100 :first 1 :committed)`. The outcome defaults to `:committed`. |
| `(c.receipt-status :compute 1)` | Owner only. Count pending requests and distinct depositors in generation 1. |
| `(c.track-deposit :compute 100 :first 1)` | Register an intention before sending a deposit that might never arrive. Ordinary deposits register automatically. |
| `(c.forget-receipts :compute 1)` | Owner only. Discard legacy evidence after manual reconciliation. Pending acknowledgements block this operation. |
| `(c.compact :ledger :compute 1)` | Owner only. Close generation 1, keep the totals and [reuse names in generation 2](../BUDGETS.md#reuse-a-deposit-name). Open local grants return `:busy`. Late deposits return `:stale`. Their outcome becomes `:unknown` after reclamation. |
| `(c.ledger-epoch :compute)` | Read the current generation for new deposits and local grants. Keep the original generation for a retry. |
| `(c.compact-ledger :compute 1)` | Same as `(c.compact :ledger :compute 1)`. An open local grant returns `:busy`. |
| `(c.grant-ledger :worker :compute [:spend] 20)` | Bind that account to the worker. Allow up to 20 ms per grant. Choose any combination of `:balance`, `:deposit` and `:spend`. For SQL spending append `:sqlite` or `:driver`. |
| `(c.spend :worker 20 :invoice)` | Use the worker's bound spending right. A hosted grant launches that worker. A guest grant refuels its approved recipient. A remote grant requires the exact amount and reference. Collect by ticket. |
| `(c.revoke :worker :ledger)` | Stop new use of this grant. Admitted work keeps its original reservation and settles normally. |

### Local grants

Use `refuel` to pay a particular actor directly. Use `reserve` when the holder should choose the recipient later. Reserve 1–250 whole ms on the selected ledger. The [desktop guest ledger](../display/README.md#hand-someone-one-cpu-grant) supports these commands for live actors. To delegate spending there, pass a reservation to a callback. The desktop also supports delegated balance and deposit rights. The [guest ledger](../sql/README.md#one-grant-one-recipient) serves `:sqlite` and `:driver`.

| Expression | What it does |
|---|---|
| `(global grant (c.reserve :physics 1 :second))` | Hold 1 ms from `:physics` under the reference `:second`. Save the handle. Append the epoch to pin the request. |
| `(c.give :simulation grant)` | Transfer the reservation once. An active actor leaves the new grant usable. For a prepared SQL transfer, retry the same recipient. |
| `(c.surrender grant)` | Return a reserved grant before transferring it. This is an alternative to `give`. |

### Remote grants

The [two-machine walkthrough](../BUDGETS.md#follow-the-binding) uses two trusted owners. Here `peer`, `grant` and `receipt` come from that exchange. A remote grant identifies a single job and cannot be passed to `give`.

| Expression | What it does |
|---|---|
| `(c.endpoint :worker)` | On the receiver, get the destination for this actor in the native ledger. |
| `(c.lend :compute 20 :invoice peer :worker)` | At home, reserve 20 ms in the SQL ledger for one request at that endpoint. An exact retry returns the original ticket. |
| `(c.accept grant)` | The receiving owner installs a spend-only binding for that job. |
| `(c.loan :compute :invoice)` | At home, inspect the reservation or its settled receipt. |
| `(c.settle receipt)` | At home, submit the matching receipt and release unused time. Replaying it cannot charge twice. |

### Drawing and desktop

On the [live desktop](../display/README.md#frame-rate-and-credit), `:frame` counts pictures and `:last-cpu` samples the most recent completed turn once available. `:remaining_us` is the current grant in microseconds when a reading is available. For `:blocked-by "display"`, [check the compositor](../display/README.md#when-every-picture-freezes) before paying a client again. The last two commands use the separate landscape guest.

| Expression | What it does |
|---|---|
| `(c.display)` | Read the live CPU count and the latest reports for all actors. |
| `(c.display :simulation)` | Read the status of this client. Save the record to address its `:boot` and `:generation`. The name alone targets the current execution. |
| `(c.kill :simulation)` | Retire a [live Drawterm client](../display/README.md#stop-the-physics-demo). Also accepts `:clock` or the [SQL guest's query actor](../sql/README.md#terminate-just-the-query-actor) `:sqlite`. The trusted console has these specific rights. Use `c.hide` to pause a view. |
| `(c.surface :sky)` | Create a named destination for a 384 × 240 frame. Bind it with `(c.bind :artist :surface :sky)`. |
| `(c.build :zulu "display/utc.adb")` | After `(c.fork :timepiece :zulu)`, import the Ada body. A third argument can supply a matching specification file. Your [hosted compiler](../display/README.md#edit-source-with-the-hosted-compiler) publishes the AArch64 ELF in the fork. |
| `(c.text :zulu :source)` | Read the stored text. Pass a third argument to replace it. Use `:interface` for a separate specification. |
| `(c.build :zulu)` | Recompile from Space objects. Inspect `(c.show :gnat)`, `(c.text :gnat :diagnostics)` and `(c.reads :zulu :elf-aarch64)`. |
| `(c.boot :quiet)` | [Try a fork for one boot](../display/README.md#try-a-desktop-for-one-boot). The owner can inspect with `(c.boot)` or cancel with `(c.boot :desktop-boot)`. The parent remains the default. |
| `(c.put :desktop-boot :extra :utc)` | [Start the saved clock](../display/README.md#reopen-a-saved-clock) at the next boot with up to 50 ms of `:time`. Undo with `(c.remove :desktop-boot :extra)`. |
| `(c.start :utc)` | Load the actor's current ELF with its bound surface and input. [Use the free third channel](../display/README.md#load-a-utc-clock-without-rebooting) while the simulation runs. Supply a separate CPU grant. |
| `(c.refuel :utc :time 50 :world)` | Give the new clock 50 ms of guest CPU from the desktop's `:time` account. Use a fresh reference for a new grant and the same reference for a retry in this epoch. |
| `(c.hide :utc)` | Release the visible surface. The actor keeps its channel, execution state and credit. |
| `(c.present :utc)` | Show the running actor on its currently bound surface. Use this after hiding or rebinding the surface. |
| `(c.restart :simulation)` | [Replay a retired client's last accepted ELF and input](../display/README.md#restart-without-rebooting) on its current surface. Use `start` for newly built code. Both require fresh credit. |
| `(c.painter)` | Install the example SPARK program after `./display/build.sh`. Bind it with `(c.bind :artist :program :painter)`. |
| `(c.draw :artist :dusk)` | Draw on the bound surface through a single-CPU Apple Virtualization guest. Choose `:dawn`, `:dusk` or `:night`. [Open the graphical Fennel terminal](../display/README.md). |

### Guest connections

The `connect` commands below apply to the standalone REPL. The live desktop already has a guest. Close the desktop with Ctrl-D to settle its grants and shut it down.

| Expression | What it does |
|---|---|
| `(c.cpus)` | Read the native launch default from `CADET_CPUS` or use 4. An explicit count overrides it. See [guest sizes](../README.md#choose-a-cpu-count). |
| `(c.connect :hvf)` | Boot the fixed four-CPU [Lua formula guest](../formula/LIVE.md) once. Use `:tcg` for emulation. |
| `(c.connect :hvf :network 10)` | After `./net/initial/build.sh`, boot the [SPARK network guest](../net/STACK.md#run-the-stack-on-the-desktop-kernel). Choose 4–36 CPUs or omit the count for the default. The optional ledger path goes before the count. |
| `(c.connect :hvf :native 10)` | Boot a ten-CPU [native guest](../LOADER.md) with four network actors suspended until you fund them. Choose 4–36 vCPUs. Omit the count for the launch default. The worker opens `sponsors.sqlite` in this collection. For a different ledger, put its path before the optional count. See [who pays](../BUDGETS.md). |
| `(c.disconnect)` | Release unspent network credit and discard any pending packet. While a clerk is running, the worker finishes admitted work and refunds credit in the background. A direct Fennel `submit` still loses its outstanding reply. |

### Clerks and scheduling

These scheduler commands apply to the clerk guest. The [live desktop schedulers](../kernel/initial/README.md#can-work-continue-without-cpu-0) start with the guest and share a queue page.

| Expression | What it does |
|---|---|
| `(c.clerk)` | Installs the [native example](../LOADER.md) in the current collection after `./native/build.sh`. Preserves an installed executable. |
| `(c.executable :clerk :aarch64 "build/native/clerk.elf")` | Save a copy of the file and publish its object name under `:elf-aarch64` in the clerk Space. |
| `(c.spawn :worker :billing 50 :invoice)` | Reserve 50 ms from billing's persistent account and dispatch the bound actor. Omit the request ID to generate one. [Two clerks can run concurrently](../LOADER.md#run-two-clerks-concurrently) with separate sponsors. An unfunded request runs nothing. |
| `(c.spawn-all [[:a :red 250 :first] [:b :blue 125 :second]])` | [Time-slice up to eight clerks](../LOADER.md#eight-clerks-across-cpus). Each row supplies actor, sponsor, grant in ms and optional ID. Each receipt records its own slices and migrations. |
| `(c.spawn-all [[:worker :billing 250 :invoice]] {:steal-ms 3})` | [Allow idle CPUs to take queued turns](../LOADER.md#work-stealing) after 3 ms. Accepts 1–250 whole ms. Omit the option to keep the original assignments. Collect by ID and inspect `steals`, `claim_misses` and each slice's `source`, `cpu`, `generation` and `miss_mask`. |
| `(c.spawn-all [[:worker :billing 250 :protected]] {:recovery-grace-ms 12})` | [Checkpoint before each turn](../LOADER.md#recovering-a-running-clerk). Allow a peer to revoke a turn 12 ms past its timer limit. Accepts 1–250 whole ms. On recovery inspect `r.recovery` on the collected receipt. If quarantined slots prevent admission, retry a `busy` ticket later using the same ID. |
| `(c.scheduler-on 2 :forward :ops2 100 3)` | [Install a private scheduler on CPU 2](../LOADER.md#one-scheduler-per-cpu). Give it 100 ms in total and 3 ms per decision. CPUs are numbered 0 through `cpus - 1`. The ten loaded policy slots are shared by primaries and standbys. A new installation can return `full` without reserving credit. |
| `(c.backup-on 2 :reverse :reserve2 100 5)` | Install a standby that takes over only on CPU 2. |
| `(c.backup-on 2)` | Disarm CPU 2's waiting standby. A promoted scheduler keeps running. |
| `(c.scheduler-on 2)` | Retire CPU 2's local pair. Resume shared scheduling if installed, otherwise resident dispatch. |
| `(c.scheduler :forward :ops 100 3)` | [Install or replace a shared policy](../LOADER.md#who-pays-for-the-scheduler). Reserve 100 ms from ops for the whole installation. Give each decision 3 ms. Omitting the fourth argument gives 5 ms. |
| `(c.backup :reverse :reserve 100 5)` | [Arm a shared standby](../LOADER.md#give-each-decision-a-deadline) from the reverse program Space. Reserve 100 ms from reserve and allow 5 ms per decision. A promoted standby stays active. |
| `(c.backup)` | Disarm the waiting standby and release its unused grant. A promoted scheduler keeps running. |
| `(c.scheduler)` | Retire the shared pair. Leave all local overrides intact. |
| `(c.schedulers)` | List scheduler grants and receipts, newest first. Local receipts include a `cpu` field. Match each clerk slice's `policy` to an `epoch` here. Zero means resident scheduling. An optional argument selects the database. |
| `(c.jobs)` | List native job IDs, work forks, ledger states and charges. An optional argument selects the database. |
| `(c.collect :invoice)` | Wait for this request in any order, or [collect after disconnecting](../LOADER.md#disconnect-and-come-back). Optionally append a database path. The original fork must still match. |

### Networking

| Expression | What it does |
|---|---|
| `(c.network)` | Read this VM’s boot ID, PID, CPU count, interrupts, frames and grants. On the desktop, `sent` counts outgoing guest frames observed by the chosen relay or test peer. `(. (c.network) :peer)` shows the remote host, boot, CPU count and `resident` flag or `{:transport "test"}`. The `failed` flag reports a local relay error. It cannot establish remote liveness. Inspect `actors` for sponsors, attempt IDs and ticks. The desktop and `:network` report `worker_turns` and serial cutoffs. On the desktop those counters include both services. `:native` reports `ipis` and `quiet_us` across all online CPUs. Arrays start at index 1 for CPU 0. [Try it](../net/STACK.md#run-the-stack-on-the-desktop-kernel). |
| `(c.system-budget)` | Read the clerk and network guest's shared dispatch allowance and its separate recovery reserve. Each read costs reserve ticks. [Configure and exhaust it](../BUDGETS.md#try-recovery-at-the-repl). |
| `(c.refuel-system (c.system-budget))` | Restore empty service credit once this period. A blocked UDP call returns `:system-blocked`. Collect the original response with `(c.udp)` after refueling. |
| `(c.refuel :nic :uplink 80 :driver)` | After a [deposit](../net/STACK.md#use-the-repl-and-the-nic-together), reserve 80 ms from uplink for the NIC. Use one grant ID per sponsor and grant. Each of `:nic`, `:ipv4`, `:udp` and `:application` needs a grant before the first UDP request. Only an empty grant can be renewed. |
| `(c.udp 7001 "Hello, Keel!")` | Send 0–1,472 bytes to the selected peer. The [live desktop](../display/README.md#send-udp-from-drawterm) sends from the guest. Use `--station stud1.local` for a [running Station](../net/PAIR.md#keep-a-station-running) or `--peer stud1.local --portable` for a disposable guest. If pending, call `(c.udp)` to collect without resending. The standalone server examples send from the Mac. Port 7000 echoes. Port 7001 uppercases ASCII. The [two-guest harness](../net/PAIR.md) also supports asynchronous collection. An exhausted actor returns a table naming the actor and whether the request is pending. |
| `(c.udp)` | [Collect a pending reply](../net/STACK.md#run-out-of-credit-and-resume-a-packet) after refueling. Returns `nil` if there is no outstanding packet. |

### Program disk

Follow the [complete editing example](../disk/README.md#try-it-from-fennel) for the sequence. Use the latest revision for each change. Both `edit` and `save` advance it.

| Expression | What it does |
|---|---|
| `(c.disk.open :hvf 10)` | Boot the [program disk](../disk/README.md) with ten CPUs. Omit the count for the default. |
| `(c.disk.fund :first)` | Deposit and grant 100 ms each for the driver, editor and volume from demo accounts. |
| `(c.disk.create :price "(fn [s] (+ (s.get :units) (s.get :rate)))")` | Create a source record as the owner. |
| `(c.disk.fork :price :draft 1)` | Fork revision 1 into an editable copy. |
| `(c.disk.grant :draft 2)` | Allow the editor to read and edit this fork. Publication stays with the owner. |
| `(c.disk.read :editor :draft)` | Read the fork and its revision as the editor. |
| `(c.disk.edit :editor :draft 3 9 1 "*")` | On revision 3 replace one byte at zero-based offset 9. |
| `(c.disk.save :editor :draft 4 "(fn [] 42)")` | Replace the entire source at the specified revision. |
| `(c.disk.publish :owner :draft 4)` | Publish the fork if still at revision 4 and its base still matches. After a successful `save` at 4, use the new revision instead. |
| `(c.disk.revoke :draft 5)` | Withdraw the editor’s grant at revision 5. |
| `(c.disk.status)` | Inspect the device and actor grants. |
| `(c.disk.refuel :editor :editing 50 :next)` | Grant 50 ms from a funded Mac account. |
| `(c.disk.collect)` | Collect a pending reply after the service resumes. |
| `(c.disk.close)` | Close the guest. Reopen the same collection to use the saved disk. |

### Guest SQLite

The [SQL guest](../sql/README.md#try-it) keeps its application database separate from the bookkeeper. Select `(c.bind-ledger :user :sql)` to route ordinary account commands there.

| Expression | What it does |
|---|---|
| `(c.sql.open :hvf 10)` | Boot the [SQL guest](../sql/README.md) with ten CPUs. Omit the count for the default. |
| `(c.sql.fund :first)` | Give the query and application driver actors 100 ms each from demo accounts. |
| `(c.sql.deposit :compute 50 :first)` | Owner shortcut to deposit 50 ms into the guest account, regardless of the selected ledger. |
| `(c.sql.balance :compute)` | Check the guest balance in nanoseconds. |
| `(c.sql.receipt :compute 50 :first 1)` | Look up that deposit on the guest ledger. |
| `(c.sql.refuel :sqlite :compute 50 :next)` | Directly fund the query actor from the guest ledger. Use `:driver` for its I/O service. |
| `(c.sql.exec "SELECT sqlite_version()")` | Execute SQL in the application database. Read `:text` in the reply. |
| `(c.sql.flush)` | Flush dirty pages for the transaction recovery test. This does not commit the transaction. |
| `(c.sql.status)` | Read application credit in `:remaining_us` and service credit in `:machine_us`. |
| `(c.sql.collect)` | Collect a pending query after refueling. |
| `(c.kill :sqlite)` | Retire the query actor until the next boot. The bookkeeper keeps running. |
| `(c.sql.close)` | Close the SQL guest. An existing `:sql` binding stays selected until you change it. |

### Staged jobs and guest formulas

`stage` and `install` prepare jobs in [hosted storage](../storage/README.md). `submit` sends a computation to the [running Lua guest](../formula/LIVE.md).

| Expression | What it does |
|---|---|
| `(c.stage :worker :billing 50 :first "build/storage/orders.sqlite")` | Save a native job to [hosted SQLite for a storage guest](../storage/NATIVE.md). The 50 ms cap draws on billing's persistent account at dispatch. Repeating an identical submission with ID `:first` is safe. |
| `(c.recover :quote :first "build/storage/orders.sqlite")` | Check request `:first` and import a published answer into the original work fork once. Repeat after reopening the collection without reconnecting or rebinding. |
| `(c.install :shop :billing 50 "build/storage/shop.sqlite")` | Copy the current units, rate and saved total formula to a new [SQLite Space revision](../storage/README.md) with a 50 ms cap per attempt. Fund the sponsor separately. |
| `(c.deposit :billing 100 :initial "build/storage/shop.sqlite")` | Add 100 ms of guest CPU time to billing across Spaces in this database. Append the generation after the path for an account that has been compacted. Retry with the same ID, amount and generation. |
| `(c.balance :billing "build/storage/shop.sqlite")` | Read funded, held, spent, forfeited and available credit in nanoseconds. This account survives reboots and is independent of the hosted instruction meter in `cadet.fund`. |
| `(c.submit :trial :total :billing 50 "(fn [s] (* (s.get :units) (s.get :rate)))")` | Submit a fork calculation with a 50 ms grant and return a ticket. Omit source for a saved formula. |
| `(c.collect)` | Wait for the only outstanding reply. Specify a request ID if several are pending. Store it only if the fork still matches. Check the returned status and tick counts. |

## Reading the merge result

| Result | Meaning |
|---|---|
| `ready` | The output and its tracked inputs passed the preview. |
| `stored N` | The parent accepted the change at cursor N. |
| `already` | The same result is present or the requested deletion already holds. |
| `stale` | An input changed. Inspect `cadet.diff` and recompute from a fresh fork. |
| `managed` | A formula owns that output in the parent or fork. Merge the desired inputs instead. Definitions and grants never merge. |
| `untracked` | The write predates read tracking and the parent has advanced. Its dependencies cannot be reconstructed. Recompute from a new fork. |
| `deleted` | The parent deleted the target, including a name created and deleted after the fork. |
| `changed` | The parent edited or replaced the target itself. Recreating the same value still produces a different version. |
| `occupied` | Both sides independently created the same name. |
| `unchanged` | The selected key has no fork change. |

## Reading a formula report

The [worked example](SPACES.md#make-the-total-follow-the-rate) saves source text. A formula receives a read-only view with `s.get` and returns one integer or token. It has no captured REPL variables. Only trusted local code belongs here. Source is limited to 120 bytes because the journal stores it as a hexadecimal token. `cadet.reads` includes the version of the source under an internal name such as `_fn-total`.

| Status | What to do |
|---|---|
| `current` | Read the result with `cadet.get`. A valid cached result can remain current with zero credit. |
| `unfunded` | Review the source and fund the formula. Grants expire on exit and never follow a fork. |
| `exhausted` | Add credit to retry from the beginning. The committed input is safe. |
| `full` | Run `(cadet.compact :main)` to make room for the pending output. |
| `failed` | Read `reason`. Correct a missing input, break a cycle or replace a faulty definition. |

Only `current` means the reported `last` value is usable. A formula runs synchronously after funding, a relevant write or a merge. Each result is a separate journal event. Between commits, Cadet checks the recorded versions before exposing a cached answer. Failed attempts consume credit. A changed input can wake a failed calculation. Dynamic branches replace the read set on each success. See [the hosted implementation](formulas.lua) for the instruction meter and [the restart test](formulas-reopen.fnl) for examples.

## What the check covers

The [host](desk.lua) records the bound Space reads made during each `cadet.run`. Each write saves all reads up to that point in its own journal record. A later read cannot affect an earlier write. The [validator](inputs.lua) follows recorded inputs of derived values, records missing names and treats `s.show` as a scan. The check is conservative. Even a value read only for logging may block a merge. A fork can intentionally change an input for a what-if calculation while its parent stays at the original version.

Tracking covers the bound view and the equivalent named reads on that Space during the invocation. It cannot infer dependencies from values captured before the job, other Spaces, files, time or arbitrary Lua operations. A direct `cadet.put` outside a job is a manual write. A multi-key merge can accept one key and reject another. A job error does not roll back earlier writes.

The hosted actors are Lua coroutines in one trusted macOS process. They share a runtime. There is no guest scheduler, kernel-enforced isolation or virtual NIC involved. Use trusted Fennel code. `put` accepts integers and single tokens containing letters, digits, underscores or hyphens. `text` writes a short object name to the journal and stores the text separately. It accepts 1 to 65,536 bytes without NUL characters. The example journal accepts eight writes between compactions. An encoded record including its reads must fit in 448 bytes. An oversized write fails before appending.

## Setup and verification

The launcher uses a Mac C compiler, Lua 5.4.8 and Fennel 1.5.3. On a fresh checkout, run `./policy/host.sh` once from Keel to fetch and build missing tools locally. It requires no guest cross-compiler. The launcher works offline once the tools are present. Run `./spaces/repl.sh --check` for the [actor](forks.fnl), [restart](resume.fnl), [namespace](namespaces.fnl), [supervision](supervision.fnl), [read tracking](reads.fnl), [cold reopen](reads-reopen.fnl), [formula](formulas.fnl) and [formula restart](formulas-reopen.fnl) tests.
