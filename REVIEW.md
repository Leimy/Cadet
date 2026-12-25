# A checkpoint for Keel and Cadet

**Keel decides whether an execution may run, touch memory or signal a neighbor. Cadet decides what that execution means.** A quote, an invoice and a sponsor account are all Cadet concepts. Take the remote clerk as a test. We changed the machines that agree to pay for a computation, yet both kernels still see a local grant in timer ticks.

## What makes Keel a microkernel?

Follow one turn of the [live desktop](display/README.md). EL1 is privileged kernel mode. EL0 is guest user mode. The Mac hosts the shell and the tools that prepare a program.

| Step | Where the decision happens |
|---|---|
| Boot | [Entry](kernel/initial/entry.S) brings up the CPUs. [Machine.Boot](kernel/initial/machine.adb) starts one actor with the board's authority, memory and time. |
| Create services | In EL0, [Network_Start](net/initial/network_start.adb) configures the device. [Start](display/initial/start.adb) calls [Launch](display/initial/launch.adb) to create a scheduler per CPU and a serial actor. Init runs the CPU 0 scheduler and waits. |
| Select the desktop | The [collection actor](display/trial.inc) consumes any [one-boot selection](display/README.md#try-a-desktop-for-one-boot). The [EL0 loader](display/initial/space_loader.adb) checks the trial before admission. The parent stays available on disk. |
| Admit a drawing program | The Mac [compiles source](spaces/compiler.lua) on request. The guest [resolves bindings](display/resolve.inc) and [reserves credit](display/desktop-book.c). The [CPU 0 scheduler](display/initial/desktop.adb) [checks the ELF](display/initial/images.adb), installs it through Keel, connects the channel and grants several schedulers permission to run it. |
| Find work | CPU 0 posts input. [Peer schedulers](display/initial/services.adb) look in their own queues, then steal queued work. They share a [queue page](display/initial/work_queues.ads). The worker's private data stays in its own address space. |
| Execute | [Machine.Trap](kernel/initial/machine.adb) checks the caller, identity, ready state and time under a lock. It switches address spaces and sets a deadline. The worker pays while it runs. Only the owner may collect the result and refund. |
| Send a datagram | The [console](display/README.md#send-udp-from-drawterm) uses the existing guest. The [EL0 coordinator](net/initial/network.adb) hands the request to the network actors. Only the driver can touch the VirtIO registers. |
| Present a frame | The [compositor](display/live/compositor.adb) exchanges messages with clients. CPU 0 waits for the queues to settle before taking a snapshot. The serial actor moves bytes and the Mac draws the result. |

**Authority and scheduling are separate.** The owner can replace or clear the delegated run set with `svc #3` and add a runner with `#19`. A grant names a slot and a boot identity so a replacement in that slot inherits no permission. Winning the user-mode queue race still requires passing Keel's `Run` check (`#4`). See [the full list of kernel operations](kernel/initial/README.md#what-keel-knows).

**What is still fixed?** This kernel has 48 contexts and a single lock for kernel state transitions. The desktop sets aside four network actors, three drawing clients and a compositor even at 36 CPUs. When CPU 0's scheduler exhausts its allowance, peers can [continue published work](kernel/initial/README.md#can-work-continue-without-cpu-0). New input, pictures and retirement still wait for CPU 0. A queued continuation can move. A claim held by a failed CPU cannot.

### Which guest does the clerk exercise use?

The following walkthrough uses the **clerk and network guest**. Its [board code](net/platform.c) and [page builder](kernel/native-pages.c) set up 23 contexts including eight clerk or supervisor slots. The privileged [dispatcher](kernel/dispatch.c) knows the issuer and dispatcher roles. It checks [delegation](kernel/delegation.inc), [notifications](kernel/notify.inc) and [credit](budget/credit.adb). A [user-mode scheduler](native/scheduler.c) can load a [placement policy](native/choose.c). The program disk and SQL guests share this runtime `kernel.bin`.

The desktop, [network-only guest](net/STACK.md#run-the-stack-on-the-desktop-kernel) and [standalone examples](kernel/initial/README.md) share a different privileged image built from SPARK and assembly. The [link check](kernel/initial/check-link.py) verifies the inputs. See the [kernel source map](kernel/README.md) and [limits of the proofs](VERIFICATION.md).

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

`connect` boots the clerk and network guest. Substitute `:tcg` for `:hvf` to use emulation. `spend` submits the job using the actor's authority. The [clerk](native/clerk.c) reads two inputs through a restricted interface. The guest meters execution. `collect` checks the saved versions, writes 42 to the working fork and returns a receipt. The clerk has no database handle or general access to your collection. Disconnecting stops the session. The namespace, result and accounting survive.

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
| Live desktop source, ELFs, bindings and grants | `text`, `build`, `resolve`, `start`, `refuel` | The [collection actor](display/collection.c) saves program Spaces and namespaces in `.cadet-live/spaces.raw`. The [guest bookkeeper](display/README.md#who-pays-the-bookkeeper) owns `.cadet-live/sponsors.raw`. Clean shutdown settles active grants. [Reopen a clock](display/README.md#reopen-a-saved-clock) with a new execution and fresh credit. |
| Service descriptions and latest measurements | `show :station`, `show :outputs` | [Guest Spaces](display/live/registry.adb) in compositor memory. A provider's retirement withdraws its entries. A guest reboot clears the history. |
| Native program editing | `cadet.disk.*` | [Program disk](disk/README.md) in `programs.raw` with a specialized parent and fork |

**The application interface should be structured.** The guest bookkeeper is an example. A caller asks for a reservation by payer, amount and ID. Only the service knows about SQL rows and transactions. The SQL prompt is useful for testing the engine and crash recovery. Ordinary Spaces still use hosted journals.

For general persistence, the next design to review is a Space service that owns SQLite. Give actors a binding and explicit read, edit or publish rights. Keep key versions, tombstones, read sets, request IDs and fork bases durable. Commit a change and its retry result together. The existing Space operations should keep their meanings when that storage changes. Giving an editor a fork should never grant the ability to publish it.

## What if the bookkeeper stops?

In the SQL guest, the [issuer](sql/issuer.inc) gives the bookkeeper and physical block hub **250 ms each at boot**. This lets them process the first deposit without looking up their own credit. The [native dispatcher's recovery allowance](BUDGETS.md#how-does-the-machine-refuel-itself) serves a different purpose. It cannot currently revive these two actors.

Try `./spaces/repl.sh --fresh sql/reserve.fnl` after the SQL build. The [test](sql/reserve.fnl) reserves 20 ms from 50 ms and drives the ledger until `:reserve-empty`. A balance is then unavailable. A deposit fails and clean shutdown cannot be confirmed. The warning is expected. A new guest opens the same disk and finds **20 ms still held and 30 ms available**. Reboot restores service credit. It does not cancel a remote promise.

**Proposal for the SQL guest.** The desktop already gives its schedulers and serial actor [independent windows](BUDGETS.md#who-pays-on-the-live-desktop). For storage, give a small, trusted first actor in EL0 a boot-granted right to maintain essential services. Protect enough CPU time for that actor, its dispatch path, the bookkeeper and the block hub independently of every account they serve. Limit and renew this reserve as needed, with a one-shot deadline when recovery work is pending. Ordinary clients must be unable to consume it. On exhaustion stop new admissions, restore the service path, reconcile existing receipts and only then reopen admission. A failed service should be restartable without losing its holds.

The goal is a guaranteed opportunity to recover on working hardware, with bounded work on each attempt. An unlimited account in the stalled database would still require the database to run. Keel can enforce time and isolation while a supervisor owns restart policy. **This supervisor is a design proposal. Today recovery here requires reboot.**

## The two-machine test

[Run the remote clerk and lose the receipt](BUDGETS.md#one-job-on-another-machine). The important rule is that silence tells us nothing about whether the job ran. A disconnected clerk can finish its authorized work. The payer keeps the maximum charge reserved until a matching receipt arrives. If evidence is permanently lost, the hold remains unresolved.

Open questions include which services need independent recovery time, how to restore a stalled service while preserving its holds, and what a general persistent Space must guarantee.
