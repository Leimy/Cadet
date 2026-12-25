# Cadet design principles

Cadet is a distributed operating system experiment. Keel is its small AArch64 kernel. The guiding question is whether an actor can use the same operations to work with a local or remote service while still knowing when a request might have failed or a reply might have been lost.

## Everything is a Space

Unix gives many resources a common file interface. Cadet's design goal is that **even observable computation is a Space**. Ask what the current records say, what changed since a version, whose execution produced a result and who may see it. The same operations should work for a document, a namespace, a service directory and a calculation in progress.

On the [live desktop](display/README.md#watch-a-service-through-a-space), guest programs describe themselves in `:station` and publish measurements in `:outputs`. One clock reading can change every second while its description stays unchanged. Each Space has its own cursor. Publishing a result makes that result observable and leaves the actor's registers and private state private.

The [hosted compiler](display/README.md#edit-source-with-the-hosted-compiler) applies the same idea to building a program. The owner's `compiler` binding selects `gnat`, a Space holding the latest request and result. Forking `gnat` copies its records. Only the original mount serves `c.build` requests. Each program Space keeps its own source, executable and input versions.

Copying a service description preserves information about a computation. Authority to call it comes from a binding. A record may be historical, an execution may be suspended, and a new execution may have the same local name. A saved reference must distinguish those cases.

## One kernel per running host

A running Space Station uses **one Keel kernel across its CPUs**. Adding a local service means admitting an actor and binding the capabilities it needs. A new Space, a fork or another view of the directory needs no new kernel. The Station is a service directory with a different view for each caller. The kernel enforces the underlying rights without interpreting a name like `:udp`.

On the [live desktop](display/README.md#send-udp-from-drawterm), drawing and networking share one boot, one scheduler group and one [guest ledger](display/README.md#who-pays-the-bookkeeper). Each execution has its own address space and grant. When you [choose another Station as a peer](display/README.md#run-against-another-space-station), the local guest sends UDP to a service on the other host. The other kernel meters the work against that host's sponsors. Several clients can [attach to one running Station](net/PAIR.md#keep-a-station-running). Each gets its own return route. Disconnecting discards that route and leaves the Station and its grants in place. The [resident guest bookkeeper](sql/README.md#the-resident-station) owns a separate disk and recovery grant. The reconciliation endpoint accepts changes to the shared Space. It grants no access to the ledger or administrative controls. A physical Mac can also host multiple independent test VMs. The older clerk and storage experiments remain separate until their services are migrated.

## Design choices to carry forward

- **Keep working through disconnection.** An actor with a local copy should be able to do useful work without holding a distributed lock or asking a remote owner for each edit. A local commit belongs to that fork. On reconnection, validate proposed changes against the parent, preserve unresolved work and explain any refusal. [The cost of working offline](spaces/OFFLINE.md) describes the trade-off and its limits.
- **Keep Keel small and verifiable.** Write the kernel in SPARK, with minimal machine-specific assembly. Unprivileged actors may use C. Document the safety properties enforced at the boundary and [check them with TLA+, Lean and GNATprove](VERIFICATION.md#exclusive-dispatch).
- **Keep application policy in user space.** Require a reason for every privileged operation. Keel enforces memory isolation, IPC, authority and CPU limits. Actors interpret messages, choose policies and implement services. A new merge rule, program format or billing policy should require no kernel changes. The [kernel source map](kernel/README.md) shows where the current guest draws that line and which decisions are still fixed at build time.
- **Choose placement in user space.** An owner can grant several schedulers permission to run a worker. Keel enforces one running frame and charges the worker's own grant wherever it resumes. [Desktop schedulers](kernel/initial/README.md#can-work-continue-without-cpu-0) choose local work first and can steal a queued continuation without asking the owner again. The [clerk guest](LOADER.md#give-each-decision-a-deadline) separately tests replaceable policies, decision deadlines and sponsored backups.
- **Bind services per actor.** The Plan 9 inspiration is binding another machine's `/net` into one process. A Cadet actor should be able to name a network service or compiler locally and let deployment choose the provider. Remote calls still need explicit retry and failure semantics.
- **Treat I/O as messages.** A Space is a place to publish structured facts. Independent readers can observe the same event, filter by interest and resume from their own cursors. Keep the identity of an operation stable across retries.
- **Give old replicas a way back.** After compaction, returning replicas download a consistent snapshot and resume at its cursor. Disconnected edits survive on a fork. The hosted experiment accepts conditional changes to unchanged records and preserves conflicts locally.
- **Account for actual work.** Reserve credit before dispatch. Save the answer with its CPU charge so a retry can finish publication. If a crash loses the measurement, keep the uncertainty visible as a hold. Keep the means of refueling independent of the work that ran out. Restore periodic credit on demand so a quiet machine can sleep through unused periods. [Who pays for CPU time?](BUDGETS.md) describes the machine owner's role.

The hosted REPL saves [each actor's namespace](spaces/REPL.md#fork-a-namespace) in a Space. Forking it copies ordinary bindings. Supervisor grants stay with the issuing namespace. The referenced Spaces remain shared until a binding changes. The native launcher's `program`, `work` and optional `env` bindings select code, data and settings independently. A program Space holds an executable entry for each available architecture. The guest currently runs AArch64.

## Who can do what?

**The Space Station describes an actor's environment.** Ask “what can I use here?” Each answer should explain a local name, operations, units, provider and a small example. The useful shared artifact is a service description. The right to invoke the service stays with the binding. A copied description, a stale answer or a guessed name never conveys that right.

The [live desktop](display/README.md#ask-the-space-station) gives each client a read-only directory through its own channel. Its SPARK client library answers from that directory. The hosted Station also describes saved namespaces. The [guest registry](display/live/registry.adb) uses the same [Space type](spaces/guest_spaces.ads) for service descriptions and results. The writer's endpoint determines its key. The issuer's final receipt closes the execution. Keel has no global service directory.

**Discovery follows authority.** An actor can discover its own slots, their targets and the names needed to use a grant. A grant to pay one actor reveals the authorized recipient and payer. It confers no general right to list accounts, inspect another namespace or read a balance. Unknown and hidden names give the same answer. [The REPL](spaces/REPL.md#what-can-i-see) labels each Station overview with its source.

A name such as `:work` belongs to one actor's namespace. It helps the launcher find a resource. A capability limits the operations a particular actor can perform on that resource. The host currently owns the collection and is trusted to install bindings. An arbitrary Fennel expression at the owner's prompt has that owner's authority.

| Decision | Example | Enforcement |
|---|---|---|
| Map | Let a worker read inputs and publish to one destination | The launcher selects objects. Keel restricts the guest's accessible pages and endpoints. |
| Share | Two workers use the same input, with separate output forks | Bind the same object deliberately. Forking a namespace alone still shares its targets. |
| Delegate | Let a supervisor redirect a slot without reading its contents | [Limit the targets and check the grant again at commit](LOADER.md#revoke-a-running-supervisor). |
| Withdraw | Retire a mapping, invalidate an endpoint or refuse a stale receipt | Say when withdrawal takes effect. Removing a hosted name alone cannot unmap a page already in use. |
| Schedule | Let multiple schedulers compete for a turn | The owner grants each runner by identity. Keel checks the right at dispatch. A runner gets no right to inspect memory or collect the refund. |
| Pay | Let a sponsor fund one worker | A grant buys execution time. It conveys no right to inspect the worker's data. |

For every new service, describe the issuer, recipient, object, operations, lifetime and what remains possible after revocation. Check that a peer lacking the right is actually refused. Keep naming, resource ownership and billing separate.

## Where to go next

Start with [Spaces](spaces/SPACES.md), [the terminal](display/README.md) or the [experiment index](README.md#experiment-index). The experiments use different boot profiles. [Verification](VERIFICATION.md) records which properties each check covers.

The [native program disk](disk/README.md) tests this division of authority. A grant lets an editor change a fork across reboots. Publication requires the owner's separate endpoint and an unchanged parent. A useful next step is to generalize that service to multiple programs while preserving the same rights. The program disk uses the [Mac sponsor ledger](storage/README.md). The [native SQL guest](sql/README.md) keeps accounts in its own isolated SQLite actor. A SQL client has no channel to the account volume or the editor's program disk.
