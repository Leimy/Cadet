# Who spawns an actor?

Cadet should own actor creation. Keel should validate and activate the protected execution resources that some actors need. An actor is a runtime concept. A thread is a saved execution context. An address space is a memory protection boundary. They can have different lifetimes and counts.

## What runs today

The previous [boot experiment](../caps/BOOT.md) installs initial grants and prebuilds frames. This guest adds one controlled activation. The trusted image still provisions the server's entry point, private stack, address-space root and execution frame. The [EL0 bootstrap](user.S#L10) chooses when to consume a one-use grant for that template.

| Holder | Slot | Authority |
|---|---:|---|
| Bootstrap | 1 | Call the bound server after activation |
| Client cancellation continuation | 2 | Attempt cancellation of this client's current generation |
| Bootstrap | 3 | Activate the preprovisioned server once |

The fixture encodes those selectors in [dispatch](duplex.adb#L14). The bootstrap tries slot 1 for activation, succeeds on slot 3 and retries the consumed grant. Only the middle attempt can start the service. For this two-CPU fixture activation also starts CPU 1 via PSCI. CPU 1 prepares its private frame, waits for a funded request and enters EL0 at the service entry once. Subsequent calls resume the reply-and-receive continuation.

CPU bring-up and actor activation should be separate in a general system. This experiment assumes bring-up succeeds and fails the guest on an error. It does not allocate an arbitrary new address space, load an executable, create arbitrary actors or recover from failed activation.

## A proposed Cadet boundary

- **Runtime actor within a protection domain.** A language runtime can allocate an actor's state, mailbox and continuation and put it on its own ready queue. This can require no kernel transition when existing resources suffice. Actors sharing a domain rely on that runtime for isolation.
- **Independently scheduled actor.** A supervisor can supply a bounded context, an initial register frame, capabilities and a source of execution time. Keel checks resource ownership, the mapping and entry constraints and the authority to activate the context. The parent chooses which grants to give. A passive server can wait for a caller's donation.
- **Separate protection domain.** A userspace loader can arrange pages, stack and code under explicit mapping rights. Keel enforces those mappings and publishes the runnable context only after setup succeeds. The deployer can use the same actor definition with a different placement.

A possible userspace operation is `spawn(module, bindings, grants, budget, placement)`. A smaller kernel operation could be `activate(context, initial_frame, capability_set, scheduling_context)`. These are interface sketches. Names, module loading, namespace binding, placement, restart policy and recovery from a Space snapshot belong to the supervisor and runtime.

To test that boundary next, preallocate several dormant contexts, start the CPUs once, activate two servers on the same CPU, and refuse stale activation handles after a context is recycled. Control over the container must never confer ambient access to everything its creator can reach.

The [two-caller experiment](../passive/README.md) separates CPU bring-up from first dispatch. Two clients race to run one provisioned actor. The same receive continuation moves between CPUs with a fresh payer at each receive.
