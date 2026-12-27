# Would you trust this quote?

You send a colleague a price list. Seven units at six each. They work offline and send back **42**. Meanwhile you raise the price to eight and delete a draft note. They edited that note too.

The multiplication is right. Would you publish it?

[Download the early Mac preview](release/README.md), click **Guided tour** and press Return through the example. The first nine steps reproduce this race. The tour has a temporary guest and disks, so you can explore without changing your usual desktop.

## Try the same edit two ways

In both runs the worker starts with a private copy. The owner changes the rate and deletes the note. The worker submits only the total and the edited note. Nobody writes during publication.

| What the owner sees | [Plain files](mac/compare.sh) | [Cadet tour](mac/Tour.fnl) |
|---|---|---|
| Current rate | 8 | 8 |
| Publish the old total | 42 is installed | `stale` leaves the total absent |
| Publish the edited note | The note reappears | `deleted` keeps it absent |
| Ask why | Comparing the old and current rate detects the change | `(c.reads :trial :total)` names both inputs and their versions |
| Calculate again on current inputs | The application can repeat its calculation and checks | Rebind the clerk, compute 56 and accept just the total |

Run `./mac/compare.sh` from the checkout to repeat the file experiment. It stages one file per field and uses a same-directory move for each selected result. [Apple documents replacement by name](https://developer.apple.com/library/archive/documentation/System/Conceptual/ManPages_iPhoneOS/man2/rename.2.html). The operation takes two paths. It has no argument for the rate that a computation read.

**The important case is the total.** Neither party edited an existing total. Even a comparison of the destination alone would find no conflict. The conflicting edit was to another field. Cadet records those dependencies during [tracked execution](spaces/desk.lua) and [checks the input versions](spaces/inputs.lua) when you merge. The example also compacts the parent before publication.

A filesystem can be a good substrate for this. [APFS supports clones and snapshots](https://developer.apple.com/library/archive/documentation/FileManagement/Conceptual/APFS_Guide/Features/Features.html). An application can keep a base revision, record dependencies and coordinate a conditional update. The file script demonstrates the first manual check. A real multiwriter implementation also needs to close the gap between checking and publishing. The Cadet desktop serializes collection writes and checks revisions in the [guest store](display/collection.c).

**When would I keep files?** For a photo, a stream of bytes, interoperability with existing editors or a simple single-writer document, files are easier today. Cadet asks you to name fields, route work through a tracked view, inspect conflicts and sometimes recompute. It cannot infer that an answer depended on a wall clock, an external file or an untracked global. Merges report results per selected field. A group of fields has no all-or-nothing guarantee.

## Can a Space look like a desktop document?

Yes. Click **Spaces**. Open `prices` during the tour, inspect its **Info**, or choose **Fork…** to prepare an editable command. Return creates the copy. The original stays in place. The same menu opens the simulation's live output, a program or the clock's list of bindings.

| Familiar action | What to try in Cadet |
|---|---|
| Open a document | **Spaces → prices → Open** shows the fields |
| Save a copy to work on | **Fork…** keeps a link to the starting revision |
| See the changes | `(c.diff :revised)` compares a fork with its parent |
| Accept one edit | `(c.merge :revised [:total])` asks to publish one field |
| Inspect a shortcut | `(c.bindings :clock)` shows what the clock calls its program, input and surface |
| Watch a live value | `(c.get :outputs :simulation)` reads a value the guest published |

The [document window in the source build](mac/README.md#edit-a-space-in-a-document-window) puts the starting values, current parent and working copy side by side. Select a stale total to see its changed inputs, recompute the quote and choose fields for publication. The preview 3 download uses the earlier menu and prompt.

## Where the isolation comes from

The clock, simulation, display service and console driver are native guest actors with separate address spaces. Keel checks which pages an actor may access and how much CPU time it can consume. The [microkernel](kernel/initial/README.md) provides those mechanisms. User-space schedulers choose work, the bookkeeper tracks credit and the storage actors run SQLite.

The guided tour interrupts the console driver while it is answering. A supervisor starts another execution. The old handle returns `stale`, the guest boot stays the same and you can still read 56. This is one recovery path. Host memory, the VM and the supervisor all have to survive it.

The price clerk is a **hosted Fennel function**. In the source build the clerk writes the note, and the owner separately sponsors the [saved calculation](mac/README.md#save-your-own-calculation). It does not create another protected address space. The prompt and compiler run with your Mac privileges. Use trusted code only.

### What evidence supports the safety claims?

- [Build check](kernel/initial/check-link.sh) inspects the privileged link and rejects unexpected code. The Mac guest kernel links three SPARK units and two AArch64 assembly units. Some unprivileged actors use C.
- [GNATprove](mac/prove.sh) discharged 422 checks in the selected Apple units, including bounds on the vsock driver's accesses. The model assumes the underlying assembly primitives and device behave as specified.
- [TLA+](kernel/model/Device.tla) explores a bounded model of device delegation and interrupt delivery. Removing the boot grant check allows a device on an offline boot and violates the model's invariant. [Lean](kernel/model/Device.lean) proves a fresh identity cannot inherit rearm authority in the modeled transitions.
- [Verification notes](VERIFICATION.md) distinguish these proofs from guest experiments. They do not establish correctness of the entire system, a hardware DMA sandbox, or the safety of arbitrary replacement drivers. There is no guest IOMMU in this configuration. In particular the C NIC driver remains trusted.

See [Keel from boot to a document write](ARCHITECTURE.md) for the privileged link, how IPC works and timing results from the newer source build.

## Is it fast enough to interact with?

Try `(c.measure)`. One warm-up call precedes 101 timed `(c.display)` calls. The [timer](mac/profile.lua) measures elapsed time from the hosted shell through the controller and guest and back. It excludes typing, window rendering and boot. The 51st sorted sample is the median, the 96th is p95.

Five consecutive runs of the preview 3 tour on an Apple M5, macOS 27.2.1, four virtual CPUs, default drawings active, networking off, gave these results. Each run started a fresh guest.

| Microseconds per query | Run 1 | Run 2 | Run 3 | Run 4 | Run 5 |
|---|---:|---:|---:|---:|---:|
| Median | 110 | 107 | 113 | 105 | 110 |
| p95 | 158 | 176 | 193 | 154 | 174 |

To reproduce after installation, run this in Terminal. Each invocation uses disposable disks.

```sh
for run in 1 2 3 4 5; do
  /Applications/Cadet.app/Contents/MacOS/Cadet --tour --smoke | grep median_us
done
```

That short status query is responsive on this machine. It tells us little about large merges, storage throughput, frame rate or network latency. We have no evidence that Cadet beats a filesystem on speed.

## Should we keep building it?

The strongest case so far is **work that outlives an assumption**. A derived value can carry enough information to tell you when to recompute it. The same question applies to [a compiled program and its source](Getting%20Started.md#4-make-a-clock-run-backwards).

The next test should be whether someone can inspect, repair and publish a stale result without reading the implementation or memorizing commands. If the metadata costs more effort than the mistakes it prevents, the interface has failed that test.
