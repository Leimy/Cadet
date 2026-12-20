# Run a native clerk from a program Space

A clerk multiplies `units` by `rate`. You can change **which clerk** runs and **whose quote** it sees independently, without rebuilding or rebooting the guest. The four-CPU guest starts with an ELF loader. The application arrives later over its serial link.

## Build once

From the Keel directory, use the [cross toolchain](README.md#reproduce-on-apple-silicon), QEMU and the system SQLite development headers. The build creates the guest, runtime and storage worker. It also links the sample clerk as a separate file, `build/native/clerk.elf`.

```sh
./native/build.sh
./spaces/repl.sh --fresh
```

A fresh REPL uses a disposable collection under `build/spaces`. Use `./spaces/repl.sh` without `--fresh` to keep using your normal collection. The example assumes unused names and an empty `main`.

## Choose code, data and settings

A **Space** is a named, versioned collection of records. A **fork** starts with a snapshot and keeps its own edits. A **binding** gives an actor a local name for a Space. A binding resembles an environment variable because the launcher can change what the program sees without recompiling it. The value of a binding is a reference to a Space. One such Space can hold many settings.

```text
worker/program ──► clerk    arch=aarch64   elf-aarch64=elf-…
worker/work    ──► quote    units=7        rate=6
worker/env     ──► laptop   arch=aarch64   (optional)
user/work      ──► main     units=7        rate=6
```

**Start here in every new collection.** In Fennel, `:clerk` means the string `"clerk"`. A new collection has no program under that name. `cadet.clerk` creates the program Space, chooses AArch64 and copies the sample executable into the collection. Calling it again preserves the installed executable.

```fennel
(cadet.clerk)
(cadet.show :clerk)
```

The manifest contains `arch` and `elf-aarch64`. The latter is an object name. The original build path can go away. To do the installation manually in another empty collection, the equivalent steps are `(cadet.new :clerk)`, `(cadet.put :clerk :arch :aarch64)` and `(cadet.executable :clerk :aarch64 "build/native/clerk.elf")`. Use `executable` explicitly to publish a new version.

Now fork the data and give the worker its two required bindings. The worker calls its input `work`. You decide which fork that means.

```fennel
(cadet.put :main :units 7)
(cadet.put :main :rate 6)
(cadet.fork :main :quote)
(cadet.bind :worker :program :clerk)
(cadet.bind :worker :work :quote)
(cadet.bindings :worker)
```

Boot once with `:hvf` on Apple Silicon or `:tcg` for emulation. The connection reports the ledger path. Give the sponsor 100 ms of credit under deposit ID `:initial`. Repeating the same deposit ID and amount is safe. The 50 ms in `spawn` is a ceiling for this job. Cadet reserves the full amount before dispatch and returns unused credit on settlement.

`spawn` pins the selected ELF and input versions and returns a ticket. Without an explicit request name the ticket contains a generated ID. `collect` waits for this session's outstanding reply, checks the versions and writes a successful answer to the selected fork. Rebinding affects the next dispatch.

```fennel
(cadet.connect :hvf :native)
(cadet.deposit :billing 100 :initial)
(cadet.spawn :worker :billing 50 :invoice)
(cadet.collect)
(cadet.show :quote)
(cadet.show :main)
(cadet.reads :quote :total)
```

The quote now has `total=42`. Main still has just the inputs. A typical read set looks like this.

```fennel
{:units "1-1" :rate "1-2" "@clerk:arch" "1-1" "@clerk:elf-aarch64" "1-2"}
```

The first two versions are the records the native actor actually requested. The other two identify records used to select the program in a different Space. Replacing the program or changing a used input while the job runs makes collection stale. Changing them later can block a merge. The version `"0-0"` means a key was absent and had no known deletion. Adding a previously missing selection key can also change the decision.

## Disconnect and come back

For this variation, use your regular collection (`./spaces/repl.sh`) in both sessions. Each `--fresh` creates a different collection. In the example above, stop just after `spawn` returns `:admitted`. Enter `(cadet.disconnect)` or exit the REPL with Ctrl-D. The storage worker owns QEMU. It finishes an admitted job, commits the receipt and measured charge to SQLite, then shuts the guest down. Only a REPL holding the collection's journal lock can import the result.

Open the same collection again. You can collect without booting QEMU or reconstructing the worker's bindings.

```fennel
(cadet.jobs)
(cadet.collect :invoice)
(cadet.balance :billing)
(cadet.show :quote)
```

`jobs` lists ledger states. `collect` checks a particular receipt against the fork. The two statuses describe different things.

| What you see | Meaning |
|---|---|
| `unfunded` from spawn | The sponsor could not reserve the full cap. The saved request remains `pending`. Deposit enough credit and retry the identical request. |
| `held` | There is an outstanding reservation. Check again later. If the worker itself died before saving a receipt, the [hold requires investigation](storage/README.md#does-a-retry-cost-another-grant). |
| `ready` or `published` in jobs | SQLite has a paid answer. Collection can finish an interrupted publication. |
| `stored` or `already` from collect | The answer was written to the fork, or the same write was already present. Neither case charges again. |
| `stale` | A used input, program selection or target changed. A deleted answer stays deleted. |
| `full` | Compact the fork, then retry collection with the same ID. |

The default ledger is `sponsors.sqlite` under `(cadet.where)`. To share an existing database with [staged jobs](storage/NATIVE.md), use `(cadet.connect :hvf :native "build/storage/orders.sqlite")`. This selects the database for this session. In a new session, pass the same path to `jobs`, `balance` or `collect`, for example `(cadet.collect :invoice "build/storage/orders.sqlite")`. Keep the collection at the original path for import.

Each live request ID identifies one immutable job in that database. Use a fresh ID for new work. An identical retry before import can retrieve the original receipt. Reusing the ID with changed work is refused. If you lose the ticket, look up its `request` in `cadet.jobs`. Another job on the same fork has its own receipt. Collecting either one still requires its target version to match.

To continue the walkthrough after restarting, reconnect with `(cadet.connect :hvf :native)`. The bindings and original deposit are already saved.

## Restart with two workers

Try this variation in the regular collection after collecting the first quote, while the clerk still multiplies units by rate. Use unused names for the forks. The first fork gives the second worker its own records. The second fork copies the original worker's choices of code, data and optional settings. Change only the second worker's choice of data.

```fennel
(cadet.fork :quote :estimate)
(cadet.put :estimate :rate 8)
(cadet.fork-actor :worker :alternate)
(cadet.bind :alternate :work :estimate)
(cadet.diff (cadet.namespace :alternate))
```

You should see just one changed binding. Both actors point at the same program Space, so a later change to that program will reach both on their next launch. To test different code independently, fork the program too and rebind `program` on one actor.

Press Ctrl-D and run `./spaces/repl.sh` again. First inspect the saved bindings. Then boot the guest and launch each clerk with a new request ID generated by Cadet. The existing `billing` balance must cover each 50 ms reservation at dispatch.

```fennel
(cadet.bindings :worker)
(cadet.bindings :alternate)
(cadet.balance :billing)
(cadet.connect :hvf :native)
(cadet.spawn :worker :billing 50)
(cadet.collect)
(cadet.spawn :alternate :billing 50)
(cadet.collect)
(cadet.get :quote :total)
(cadet.get :estimate :total)
```

The totals should be 42 and 56. The two namespaces survive the restart. Each launch starts a fresh execution. The sponsor is chosen by the caller on each launch. Forking a namespace creates no CPU credit.

## Revoke a running supervisor

A supervisor may need to direct the next clerk to one of two quotes. It has no reason to see the amounts, select a new executable or spend the clerk's credit. The Mac holds the namespace journals. Keel decides whether a particular redirect is within the grant.

Try this in the connected native session above with `worker/work` pointing at `quote` and both `quote` and `estimate` available. The first command grants permission. The second starts a fixed native supervisor on guest CPU 3. It proposes the destination and waits for a decision. The response includes `status="running"`, an address space identifier (`asid=3`) and a new request number (`epoch`).

```fennel
(cadet.delegate :supervisor :desk :worker [:quote :estimate])
(cadet.supervise :supervisor :desk :estimate)
```

Revoke at this point. No race against a stopwatch is required.

```fennel
(cadet.revoke :supervisor :desk)
(cadet.collect)
(cadet.bindings :worker)
```

The decision is `revoked`. The worker still points at `quote`. Revocation saves the removal, sends the withdrawal to Keel and waits for Keel's answer. Here `collect` retrieves that answer. Giving the supervisor the same permission again cannot revive its old request.

Try again with a fresh grant. This time let the supervisor finish, then withdraw the grant.

```fennel
(cadet.delegate :supervisor :desk :worker [:quote :estimate])
(cadet.supervise :supervisor :desk :estimate)
(cadet.collect)
(cadet.revoke :supervisor :desk)
(cadet.bindings :worker)
(cadet.spawn :worker :billing 50)
(cadet.collect)
```

The supervisor's result reads `decision="allowed"` and `status="redirected"`. The worker stores 56 in `estimate`. Revocation stops future redirects. It leaves a completed binding change intact. To resume the rest of the walkthrough, enter `(cadet.bind :worker :work :quote)`.

| While a proposal is pending | What happens on collection |
|---|---|
| Request an unlisted destination such as `main` | Keel returns `denied`. The original binding stands. |
| Remove or replace the grant | Keel rejects the old epoch as `revoked`. |
| Change or remove `worker/work`, even if you later restore the same name | The host withdraws the stale proposal. You see `decision="revoked"` and `status="stale"`. |
| Compact either namespace or edit an unrelated slot | The two relevant versions still match. The proposal can succeed. |
| Disconnect before collection | The bridge withdraws the proposal and drops the reply. No journal change is published. Reconnect and start a fresh proposal. |

### Where the decision happens

The [hosted Fennel callback](spaces/REPL.md#mount-a-namespace-or-delegate-one-change) still runs on the Mac via `cadet.run`. Use `cadet.supervise` for the guest experiment. The native supervisor is a small built-in EL0 loop. It receives an opaque handle for one proposed choice. Keel holds the candidate and the exact list of permitted names supplied by the trusted host. There is no service for changing `program` or reading a quote through this handle.

1. CPU 1 issues a one-use epoch. On CPU 3 the supervisor calls `PROPOSE_WORK`. The kernel acknowledges that call. The bridge pauses QEMU while the operator is at the prompt to avoid spinning four virtual CPUs.
2. On collection or withdrawal the bridge resumes QEMU. CPU 1 receives the command and waits for a fresh call from the same running supervisor. CPU 1 invalidates a withdrawn epoch before releasing CPU 3.
3. On `COMMIT_WORK`, [Keel](native/route.inc) checks the caller's page table and ASID, the operation, the live epoch and the exact destination. It consumes the epoch and reports the approved position in the list, or a refusal.
4. The [REPL](spaces/guest.lua) checks the saved grant and work versions under its single-writer lock and publishes only an approved choice to the pinned worker. The next launch resolves that binding. A lost reply cannot create a journal edit.

The [boot check](native/service.c) verifies the EL0 mappings. The supervisor has its own stack and client code. The clerk runs under ASID 6 on CPU 0 with its own ELF, data and stack. Neither can access the other's user pages. The guest handles one request at a time. Supervisor control calls are outside SQLite billing. Only a clerk launch reserves sponsor credit. The host remains the trusted administrator of actor names, grants and durable bindings.

[The regression test](native/routes.fnl) exercises both orderings, changed bindings, disconnection and native launches on the same boot. Run it with `CADET_ACCEL=hvf ./spaces/repl.sh --fresh native/routes.fnl` or substitute `tcg`.

## Replace the program while QEMU stays up

From a second terminal in the same directory, link a clerk that adds a fee of four.

```sh
./native/link.sh build/native/fee.elf native/clerk.c -DFEE=4
```

Back in Fennel, fork the **program** and replace only its AArch64 entry. Keep the same work binding.

```fennel
(cadet.fork :clerk :edited)
(cadet.executable :edited :aarch64 "build/native/fee.elf")
(cadet.bind :worker :program :edited)
(cadet.spawn :worker :billing 50)
(cadet.collect)
(cadet.diff :quote)
(cadet.merge :quote [:total])
(cadet.show :main)
```

Main now has `total=46`. The original clerk is unchanged. Publishing the code is an independent choice. To promote just the executable to the parent program, use `(cadet.merge :edited [:elf-aarch64])`. The recorded result still identifies the program Space used for the calculation. For another quote based on the updated parent, fork `main` again.

## Override architecture like a setting

A program fork can change its own `:arch`. To share a setting across programs, bind a separate configuration Space as `env`. This example gives the laptop its own override of a RISC-V default.

```fennel
(cadet.new :defaults)
(cadet.put :defaults :arch :riscv64)
(cadet.fork :defaults :laptop)
(cadet.put :laptop :arch :aarch64)
(cadet.bind :worker :env :laptop)
(cadet.run :worker :env (fn [s] (s.get :arch)))
(cadet.get :defaults :arch)
(cadet.disconnect)
```

Resolution tries the bound environment's `arch`, the program's `arch`, then the guest's reported architecture. Only the consulted records become dependencies. A fork takes a snapshot, so subsequent changes to defaults do not propagate automatically. An incompatible request fails before dispatch. The guest also checks the actual ELF header. This version runs AArch64 only. Cross-machine placement remains future work.

## What runs where

- **Mac.** The REPL saves bindings in namespace Spaces and stages a snapshot of each launch in SQLite. A [storage worker](storage/live.inc) sends the executable over a private serial connection. The collection keeps immutable files named `.elf-XXXXXX` beside the Space directories. Forks and selective merges share them by reference. Keep these files with the collection when copying it. Old objects are retained.
- **Guest CPU 1** receives the request. **CPU 2** admits a 1–250 ms grant. **CPU 0** runs [the user-mode loader](native/loader.c), then the clerk in a separate address space. **CPU 3** runs the native supervisor and returns replies. One request can be outstanding at a time.
- **Runtime.** [The startup stub](native/crt0.c) receives a versioned [startup record](native/actor.h) in `x0` and calls `actor`. [libcadet.a](native/runtime.c) provides `cadet_get` and `cadet_reply`. Keel tracks actual input reads on calls through the launch's `work` handle. Returning a signed integer replies to the caller. The current interface supports integer `units` and `rate` and a single `total` result.
- **Time.** Keel meters the clerk and its reads under one deadline. Loading and transport are outside this grant. An invalid image returns `invalid-elf` with zero clerk ticks. Exhaustion or a fault publishes nothing. Both live native dispatch and [staged jobs](storage/NATIVE.md) use the persistent ledger. A machine failure before a receipt is durable can leave a hold. Guest CPU state is never checkpointed.
- **Format.** The [link script](native/actor.ld.S) emits a static little-endian AArch64 ELF64 `ET_EXEC` with exactly two [loadable segments](https://gabi.xinuos.com/elf/07-pheader.html). The loader checks bounds, permissions and the entry point, copies initialized bytes and clears the rest of both windows and the stack. [Fixed mappings](native/service.c) give the clerk 32 KiB of executable read-only code, 32 KiB of writable data and a 16 KiB stack. Images can be up to 64 KiB. Use trusted, integer-only actors linked with this runtime. Dynamic libraries, general OS binaries and persistent process state are outside this prototype.

## Repeat the checks

Run `./native/detach.sh hvf` or `./native/detach.sh tcg` to watch a 150 ms clerk finish while its REPL is gone. This test also kills a disposable REPL on purpose. It checks a single charge, rejects a stale answer and verifies that the guest exits.

Run `./native/check.sh hvf` and `./native/check.sh tcg` after the build. [The test](native/check.fnl) links a new actor during one boot, changes bindings and inputs, rejects incompatible images, exhausts a 2 ms grant and reuses the guest. It checks that the boot image is byte-for-byte unchanged. [A fresh session](native/reopen.fnl) reopens the compacted Spaces after moving the original ELF files, then runs both saved workers with separate quotes before merging the program and launching it again.

## Why ELF?

| Choice | Trade-off for Cadet |
|---|---|
| [ELF64](https://gabi.xinuos.com/elf/07-pheader.html) | Our cross linker and inspection tools already use it. A small loader can work from loadable segments without a symbol table. |
| [9front a.out](https://raw.githubusercontent.com/9front/9front/front/sys/man/6/a.out) | An appealing compact text/data/bss layout. We'd need an emitting tool or conversion step in this build. |
| [Mach-O](https://developer.apple.com/library/archive/documentation/Performance/Conceptual/CodeFootprint/Articles/MachOOverview.html) | Familiar on the Mac. Its load commands would add a second executable format to the current guest toolchain. |
| Our own binary format | We could minimize header size, at the cost of maintaining a packer, reader and inspection tools. A small Cadet startup record already gives us control over actor semantics. |

ELF describes how to lay out the bytes. Cadet still defines what an actor can ask for, where its messages go and who pays for its CPU time.
