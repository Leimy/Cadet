# A checkpoint for Keel and Cadet

**Keel decides whether an execution may run, touch memory or signal a neighbor. Cadet decides what that execution means.** A quote, an invoice and a sponsor account are all Cadet concepts. Take the remote clerk as a test. We changed the machines that agree to pay for a computation, yet both kernels still see a local grant in timer ticks.

**Update for the bootstrap review.** [Boot one actor](kernel/initial/README.md) now separates creation, delegation, execution and collection. The [SPARK scheduler](native/initial/policy.adb) runs in its own address space and has no special kernel role. The live desktop now boots that same kernel on multiple CPUs. The [desktop initial actor](display/initial/start.adb) starts a scheduler per CPU and a separate serial actor, then waits. The network, disk and SQL profiles retain the original bootstrap. The table below describes those profiles except where it names the desktop.

## What makes Keel a microkernel?

The distinction is the authority required to do a job. Only privileged code can reliably stop a running actor at its deadline or keep it out of another actor's memory. An ordinary isolated program can choose the next job, speak a device protocol or reconcile accounts. Keeping those choices in user space lets us replace and test them independently.

| Question | Who answers today? |
|---|---|
| Which memory, device pages and communication paths exist? | Privileged [board setup](net/platform.c) establishes the initial layout. Keel installs and switches [address spaces](kernel/native-pages.c). The mappings and endpoint checks constrain each actor. |
| Can this caller launch, claim, signal or withdraw? | Keel's [trap handler](kernel/dispatch.c) checks the caller, slot and current state. A stale execution token cannot claim a new turn. [Conditional operations](kernel/delegation.inc) arbitrate a race with withdrawal. |
| Who stops a turn and counts it? | The timer traps into Keel. It saves registers, accounts for the elapsed interval with [SPARK credit routines](budget/credit.adb) and returns a continuation or final receipt. |
| Who should run next? | The [user-mode dispatcher](native/scheduler.c) and optional [loadable policy](native/choose.c) select work and placement. Keel enforces the claim, deadline and remaining credit. |
| What wakes a quiet CPU? | Keel [latches notifications](kernel/notify.inc), handles interrupts and can wake another CPU. The dispatcher chooses a deadline or indefinite sleep. A wakeup grants no credit. |
| Who builds and loads a drawing program? | The [hosted compiler](spaces/compiler.lua) runs GNAT on the Mac. The [CPU 0 scheduler](display/initial/desktop.adb) validates the ELF with its [SPARK decoder](display/initial/images.adb). The owner selects the surface and funds the execution separately. |
| What does a message mean? | Guest user-mode programs implement [networking](net/STACK.md), [display](display/README.md), [storage](disk/README.md) and [bookkeeping](sql/book.c). |
| Who owns the names and decides who pays? | The hosted [namespace service](spaces/desk.lua), [ledger bindings](spaces/ledgers.lua), owner console and the selected account service. The remote test uses two trusted consoles. |

**Where to read the actual kernel.** For the desktop, start with [entry.S](kernel/initial/entry.S) and [Machine.Trap](kernel/initial/machine.adb). For networking, start with [entry.S](kernel/entry.S) and `handle` in [dispatch.c](kernel/dispatch.c). Follow the [kernel map](kernel/README.md) for IPC, preemption and rights. EL1 is privileged kernel mode. EL0 is guest user mode. The Mac is a third environment, outside both.

**Where the prototype still specializes.** The native profile fixes 23 execution contexts, including eight clerk or supervisor slots. It knows about dispatcher and issuer roles. Board setup wires permitted channels, memory and devices at boot. There is no general operation to invent an arbitrary new address space and set of endpoints from the prompt. For example, the [live desktop](display/README.md#load-a-utc-clock-without-rebooting) lets you name surfaces at runtime. The desktop's EL0 bootstrap chooses three private client channels, so adding vCPUs does not increase the number of simultaneous drawing actors. The code combines assembly, C and Ada/SPARK with [limited proof coverage](VERIFICATION.md).

The desktop and the standalone single-actor tests share one [audited privileged image](kernel/initial/check-link.py). The network, disk and SQL builds share a separate runtime `kernel.bin`. Their boot layouts and user programs vary. Comparing those bytes is a useful check on the boundary. It does not prove the boundary correct.

## Create an actor and give it something to do

A **Space** is a named collection of versioned records. A **binding** is an entry in one actor's namespace Space. An **actor** has a name and a namespace that can outlive each individual run. Creating the namespace costs no guest CPU. A run needs code, authority to reach its inputs and a grant of time.

After [toolchain setup](README.md#reproduce-on-apple-silicon), build with `./native/build.sh` or `./sql/build.sh`. For the following exercise, start **one empty collection**. These shell commands leave your daily `.cadet` alone. Keep the shell open so you can reuse `$desk`.

```sh
./spaces/repl.sh --build
desk=$(mktemp -d build/spaces/review.XXXXXX)
build/spaces/cadet "$desk"
```

First give the new actor `:reviewer` a private working copy. Calling `cadet.new` creates data. `cadet.clerk` installs sample code in a program Space. The first `bind` creates the actor's namespace `:ns_reviewer`. In it the local name `:work` points to `:estimate` and `:program` selects the clerk. Another actor can use the same two local names for different objects.

```fennel
(cadet.new :prices)
(cadet.put :prices :units 7)
(cadet.put :prices :rate 6)
(cadet.fork :prices :estimate)
(cadet.clerk)
(cadet.bind :reviewer :work :estimate)
(cadet.bind :reviewer :program :clerk)
(cadet.resolve :reviewer :work)
```

Next choose the hosted native launch service for this local example. Deposit 100 **milliseconds of CPU time** into `:billing`. The ID `:first` makes a retry of the same deposit harmless. Give the reviewer only `:spend`, limited to 20 ms **per job**. It cannot inspect the account or deposit credit through that binding. A dedicated account can cap the aggregate. The remote experiment below uses a stricter one-job grant.

```fennel
(cadet.bind-ledger :user :host)
(cadet.deposit :billing 100 :first)
(cadet.grant-ledger :reviewer :billing [:spend] 20)
(cadet.resolve :reviewer :ledger)
(cadet.connect :hvf :native)
(cadet.spend :reviewer 20 :review-job)
(cadet.collect :review-job)
(cadet.disconnect)
(cadet.get :estimate :total)
```

`connect` boots a native guest. `spend` submits the job using the actor's authority. The [clerk ELF](native/clerk.c) reads two inputs through a restricted interface. The guest meters execution. `collect` checks the saved versions, writes 42 to the working fork and returns a receipt. The clerk has no database handle or general access to your collection. Disconnecting stops the session. The namespace, result and accounting survive.

Press **Ctrl-D** and run `build/spaces/cadet "$desk"` in the same shell. No VM is needed to inspect or merge the saved result.

```fennel
(cadet.resolve :reviewer :work)
(cadet.show :estimate)
(cadet.reads :estimate :total)
(cadet.balance :billing)
(cadet.merge :estimate [:total])
(cadet.get :prices :total)
```

`reads` on `:total` shows the input versions used to compute it. The owner chooses whether to merge it into `:prices`. If the parent rate changed, the merge would flag the stale calculation. For your normal persistent collection, `./spaces/repl.sh` reopens `.cadet`. The example directory under `build` is disposable.

An ordinary `cadet.run` callback executes hosted Fennel. A restricted `:ledger` callback proposes a single account operation. Neither starts a new native actor merely by evaluating a function. The native launch above uses a prepared job, a loadable ELF and a kernel execution slot.

## What survives and where?

| State | API | Storage today |
|---|---|---|
| Records, fork origins, read sets, actor bindings | `get`, `put`, `fork`, `merge`, `resolve` | [Hosted Space journals](spaces/SPACES.md) in the collection. Use `(cadet.where :estimate)` to inspect one. |
| Native jobs, local sponsor accounts and remote execution receipts | `spend`, `collect`, `balance` | [Hosted SQLite](storage/README.md) in `sponsors.sqlite` |
| Guest sponsor accounts and outstanding remote reservations | `deposit`, `lend`, `loan`, `settle` | Private SQLite database in the second MiB of `sqlite.raw` on the guest's VirtIO disk |
| Application SQL experiments | `cadet.sql.exec` | Separate SQLite engine and first MiB of `sqlite.raw` |
| Live desktop source, ELFs, bindings and grants | `text`, `build`, `resolve`, `start`, `refuel` | The Mac saves program Spaces, namespaces and the sponsor ledger in `.cadet-live/`. Clean shutdown settles active grants. [Reopen a clock](display/README.md#reopen-a-saved-clock) with a new execution and fresh credit. |
| Service descriptions and latest measurements | `show :station`, `show :outputs` | [Guest Spaces](display/live/registry.adb) in compositor memory. A provider's retirement withdraws its entries. A guest reboot clears the history. |
| Native program editing | `cadet.disk.*` | [Program disk](disk/README.md) in `programs.raw` with a specialized parent and fork |

**The application interface should be structured.** The guest bookkeeper is an example. A caller asks for a reservation by payer, amount and ID. Only the service knows about SQL rows and transactions. The SQL prompt is useful for testing the engine and crash recovery. Ordinary Spaces still use hosted journals.

For general persistence, the next design to review is a Space service that owns SQLite. Give actors a binding and explicit read, edit or publish rights. Keep key versions, tombstones, read sets, request IDs and fork bases durable. Commit a change and its retry result together. The existing Space operations should keep their meanings when that storage changes. Giving an editor a fork should never grant the ability to publish it.

## What if the bookkeeper stops?

The [guest issuer](sql/issuer.inc) gives the bookkeeper and physical block hub **250 ms each at boot**. This lets them process the first deposit without looking up their own credit. The [native dispatcher's recovery allowance](BUDGETS.md#how-does-the-machine-refuel-itself) serves a different purpose. It cannot currently revive these two actors.

Try `./spaces/repl.sh --fresh sql/reserve.fnl` after the SQL build. The [test](sql/reserve.fnl) reserves 20 ms from 50 ms and drives the ledger until `:reserve-empty`. A balance is then unavailable. A deposit fails and clean shutdown cannot be confirmed. The warning is expected. A new guest opens the same disk and finds **20 ms still held and 30 ms available**. Reboot restores service credit. It does not cancel a remote promise.

**Proposal for review.** Give a small, trusted first actor in EL0 a boot-granted right to maintain essential services. Protect enough CPU time for that actor, its dispatch path, the bookkeeper and the block hub independently of every account they serve. Limit and renew this reserve as needed, with a one-shot deadline when recovery work is pending. Ordinary clients must be unable to consume it. On exhaustion stop new admissions, restore the service path, reconcile existing receipts and only then reopen admission. A failed service should be restartable without losing its holds.

The goal is a guaranteed opportunity to recover on working hardware, with bounded work on each attempt. An unlimited account in the stalled database would still require the database to run. Keel can enforce time and isolation while a supervisor owns restart policy. **This supervisor is a design proposal. Today recovery here requires reboot.**

## The two-machine test

[Run the remote clerk and lose the receipt](BUDGETS.md#one-job-on-another-machine). The important rule is that silence tells us nothing about whether the job ran. A disconnected clerk can finish its authorized work. The payer keeps the maximum charge reserved until a matching receipt arrives. If evidence is permanently lost, the hold remains unresolved.

This is the stopping point. Before growing the system further, review which boot authorities belong to the first actor, which services need independent recovery time, and what a general persistent Space must guarantee.
