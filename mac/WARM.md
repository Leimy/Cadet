# Upgrade Keel inside a running VM

One Fennel prompt, one VM and several kernel boots. This is a source-tree experiment for Apple silicon. It uses a small init program, disposable disks and no network. The packaged desktop and your desktop Spaces are untouched.

## Try it

Start in `keel-spark` after the [Mac source build](../README.md#reproduce-on-apple-silicon). Use 4–16 vCPUs within the host's limit. Run one experiment at a time.

```sh
./mac/warm-build.sh
./fnl mac/warm.fnl 4 --interactive
```

The prompt belongs to the host. `c` here exposes the kernel experiment. Start with a new name for your fork.

```fennel
(c.show :keel)
(c.fork :keel :mine)
(c.put :mine :elf-aarch64 (c.get :next :elf-aarch64))
(c.show :mine)
(c.upgrade :mine)
(c.status)
```

The fork inherits the architecture, board and ELF object. Changing the fork's ELF leaves the parent alone. The first upgrade should show `:space "mine"` and `:image "next"`. The Space selects the image. Changing the Space again has no effect on the running kernel until another upgrade.

```fennel
(c.upgrade :stuck)
(c.upgrade :fault)
(c.status)
(c.rollback)
```

The first failure waits for a 250 ms deadline. The second raises a synchronous exception. Each automatically retries the last kernel that reached user mode, so both should return to the `:mine` fork running the `:next` image. The explicit rollback selects the previous working image, `:keel`. Check the unchanged PID and advancing epoch. Press Ctrl-D to shut down. A fresh VM starts on `:keel`. Your fork persists in the test collection, so reuse it by name or choose another name.

The four built-in Spaces are reserved. [The build](warm-build.sh) creates and refreshes them in a separate hosted Cadet collection at `build/vz/warm/spaces`. Cleaning that build directory removes the collection. [The Space commands](kernel-spaces.fnl) use Cadet's ordinary journal, fork and executable objects. The [runner](warm.fnl) reads the stripped AArch64 ELFs, checks their bytes against the local build and stages four images before VM launch. New forks can select those images while the VM runs. A newly compiled fifth image would need a new staging step. Trust the local build, the Mac and the Fennel prompt.

## How the switch works

1. The [SPARK initial actor](board/warm_trial.adb) receives a slot and boot epoch. It waits for the vsock reset acknowledgement before relinquishing its DMA pool. Other devices have no live queues. The actor exits with the selected slot. An invalid request or failed reset stops this test VM.
2. The [opt-in entry path](../kernel/initial/entry.S) checks secondary assignments and wakes the other CPUs. They mask interrupts, leave their address spaces and acknowledge parking on the fixed recovery page. CPU 0 waits for all acknowledgements before replacing code.
3. The [handoff routine](../kernel/initial/warm.inc) leaves the same 4 KiB recovery page in place, copies the selected kernel, synchronizes instructions and arms the virtual timer. The candidate initializes Keel and runs a user-mode probe with its own page tables, private memory and stack.
4. The [SPARK recovery decision](board/warm_policy.adb) promotes the image only after the expected probe reply. A fault or timeout causes one retry of the last accepted slot. A second failure stops the VM. The Mac sends no recovery command.
5. The accepted kernel releases the parked CPUs. Init runs and collects a new actor on each secondary and verifies its CPU number. It reopens vsock on a fresh port and reports the new epoch. The host checks the VM process, increasing guest counter, CPU count, image, epoch and recovery outcome.

The two healthy builds use the same Keel sources with `-Os` and `-O2`. The two negative controls stall or fault after kernel initialization. All four use identical recovery code. The warm profile adds one SPARK decision unit and board-specific AArch64 assembly. Space handling stays outside the kernel. The regular desktop build excludes these paths.

## Limits and evidence

This is a warm kernel restart. Guest stacks, actors, capability handles and budgets are recreated. The experiment ends at a boot health check. A failure after acceptance, a secondary that never parks, or a privileged candidate that disables the timer or damages recovery memory can still require a VM restart. The watchdog shares EL1 with the candidate. It provides no isolation from an untrusted kernel. This profile has no desktop scheduler group, active storage, NIC, live application migration or durable selection of a cold-boot kernel.

For scripted runs use the following commands.

```sh
./fnl mac/warm.fnl 4
./fnl mac/warm.fnl 10
```

Each run launches one VM and performs six transitions. On the M5 laptop, a four-CPU run took 0.40–0.45 ms for successful switches, 250.54 ms for timeout recovery and 0.45 ms for fault recovery. The ten-CPU run took 1.03–1.53 ms, 253.26 ms and 3.40 ms respectively. These are individual runs timed from sending a selection through the new guest's receipt. They exclude the Space lookup, build and VM startup. See [verification and assumptions](../VERIFICATION.md#warm-kernel-handoff).
