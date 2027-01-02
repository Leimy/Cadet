# Optional networked desktop and Drawterm

[Cadet for Mac](../mac/README.md) runs the multicore desktop with AppKit, [guest and hosted prompts](../mac/README.md#the-guest-prompt) and two private guest disks. Its local Apple Virtualization.framework board uses vsock. Use this optional setup for the networked desktop or the older graphical experiments. The networked board uses QEMU and supports Ethernet. The optional VirtIO socket painter uses 9vz. Both graphical paths here require [our Drawterm fork](#build-the-cocoa-drawterm-fork) with graphical `-D` support. The native Mac app handles vsock directly.

**Want both clocks and the simulation?** Start with `./display/terminal.sh --live`, then [add the UTC clock](#load-a-utc-clock-without-rebooting) and [edit its source in Fennel](#edit-source-with-the-hosted-compiler). [Set your saved clock to start automatically](#reopen-a-saved-clock) when the guest boots.

The live guest boots [one initial actor on 4–36 CPUs](../kernel/initial/README.md#one-actor-on-multiple-cpus). Try `./display/terminal.sh --live --fresh --cpus 10` for a disposable desktop. The [initial actor](../net/initial/network_start.adb) configures the NIC's DMA translation, then [starts](initial/start.adb) a scheduler on every CPU and a separate serial actor, then waits. The [CPU 0 scheduler](initial/desktop.adb) loads drawing programs and the four network actors. The [worker schedulers](../kernel/initial/README.md#can-work-continue-without-cpu-0) choose turns and steal queued work from one another. Keel's privileged boot and trap code use SPARK and AArch64 assembly.

## Work offline with a Station Space

Imagine two people editing a price list on a plane. Each needs a local copy they can change. When they reconnect, the Station can say which prices changed in the meantime. An old copy must never silently put a withdrawn item back on sale.

[Build Drawterm](#build-the-cocoa-drawterm-fork) and [check the resident Station](../net/PAIR.md#keep-a-station-running) first. You can do this whole exercise on one laptop. Open two Mac terminal windows and run one line in each. Each starts a separate four-CPU guest, Fennel prompt and saved collection.

```sh
./display/terminal.sh --live --desk alice --station stud1.local
./display/terminal.sh --live --desk bob --station stud1.local
```

**1. Fund the connection in each online guest.** Space reads and merges use both guests' network actors on UDP port 7002. Run these forms in each fresh online boot, including after reconnecting. The deposit adds 400 ms to the local `:uplink` account. Each actor gets 100 ms of execution time. The references include the boot ID so repeating this setup in one boot cannot double the deposit. The Station funds its own actors.

```fennel
(c.deposit :uplink 400 (. (c.network) :boot))
(each [_ a (ipairs [:nic :ipv4 :udp :application])]
  (c.refuel a :uplink 100 (.. (. (c.network) :boot) "-" a)))
```

Use a trusted LAN and non-sensitive data. The resident hosts authenticate packets, but the contents travel in cleartext. If the Station predates guest SQLite, [upgrade it once](../net/PAIR.md#keep-a-station-running) before connecting.

**Find the parent.** In Alice's Drawterm, inspect the mount. `:station` is the guest's live service directory. `:shared` is the resident Station's persistent Space. If a local Space already uses that name, find the suffixed mount with `(c.spaces)`. Both clients should see the same Space ID in `c.info`.

```fennel
(c.info :shared)
(c.show :shared)
```

**2. Set up the example once, in Alice.** Use unused keys and fresh fork names. A fork copies a consistent snapshot and remembers the parent ID and revision. Writing only changes the fork. Merge asks the parent to accept the selected keys, one at a time.

```fennel
(c.fork :shared :seed)
(c.put :seed :rate 6)
(c.put :seed :note :original)
(c.merge :seed [:rate :note])
```

**3. Take a copy in each window.** Run these forms in **both** after Alice publishes. Each desk can call its own copy `:draft`. The copies have independent identities.

```fennel
(c.fork :shared :draft)
(c.show :draft)
```

Close both windows with **Ctrl-D** at empty prompts. Reopen the same desks **without** a Station connection. The guests keep the journals in `.cadet-desktops/alice/spaces.raw` and `.cadet-desktops/bob/spaces.raw`. Avoid `--fresh` for work you want to keep.

```sh
./display/terminal.sh --live --desk alice
./display/terminal.sh --live --desk bob
```

**4. Work offline.** In Alice, change the price and withdraw the note.

```fennel
(c.put :draft :rate 7)
(c.remove :draft :note)
```

In Bob, change both and add an independent key.

```fennel
(c.put :draft :rate 8)
(c.put :draft :note :late)
(c.put :draft :units 42)
```

**5. Reconcile.** Close both with Ctrl-D and repeat the two original commands with `--station stud1.local`. Repeat step 1 in both new guests. Keep the existing drafts. In Alice, preview and publish first.

```fennel
(c.diff :draft)
(c.merge :draft [:rate :note])
```

In Bob, compare the base, current parent and local edits before publishing.

```fennel
(c.diff :draft)
(c.merge :draft [:rate :note :units])
(c.show :shared)
(c.show :draft)
```

| Key | Bob's result | Parent | Bob's copy |
|---|---|---|---|
| `:rate` | `changed` | 7 | 8 |
| `:note` | `deleted` | absent | `:late` |
| `:units` | `stored` with a revision | 42 | 42 |

**The first valid change stands.** If Bob publishes first, Alice's old delete gets `changed`. If a key was absent when Bob forked, then created and deleted while he was away, his old creation gets `deleted`. To resolve a conflict, fork the current parent under a new name, inspect it and deliberately reapply only the changes you want. A new fork taken after deletion can intentionally recreate the key.

This Space holds integers and single tokens. The Fennel prompt plans the merge locally. The Station guest checks the proposed change, commits it to [its own SQLite database](../sql/README.md#the-resident-station) on VirtIO block storage and then answers over UDP. SSH sets up the route and reports status. If a reply is lost, reopen the same desk, fund the new guest and repeat the merge. An unchanged, committed edit reports `already`. [How snapshot and retry checks work](../net/PAIR.md#persistent-station-space).

## Send UDP from Drawterm

### Run against another Space Station

For a Station already running on `stud1.local`, use this command from `keel-spark`. It starts one local guest and attaches to the existing remote guest.

```sh
./display/terminal.sh --live --fresh --cpus 10 --station stud1.local
```

Close Drawterm with Ctrl-D on an empty line. Open it again with the same command. Compare `(. (c.network) :peer)` in both windows. The remote boot should be unchanged. [See the tested 10-to-36 CPU attachment](../build/display/udp-station.png). A second desktop can attach while the first is open. Use `--fresh` to give each a separate collection. Omit it for a saved local desktop.

| Desired destination | Launcher options | When you close Drawterm |
|---|---|---|
| [Existing Station](../net/PAIR.md#keep-a-station-running) | `--station stud1.local` | Only your client detaches. The remote grants, other clients and receiver continue. |
| [Temporary second guest](../net/PAIR.md#connect-a-live-desktop) | `--peer stud1.local --peer-cpus 36 --portable` | Its separate VM and temporary ledger go away. |
| [Mac test peer](../storage/desktop-net.inc) | Omit both options | Everything is local. |

The receiver hosts four actors for the NIC, IPv4, UDP and application. SSH sets up the route through the owner's account. **Application traffic crosses the LAN as unencrypted UDP**. Use a trusted network and non-sensitive data. A new attachment has a fresh return address. You can send a new request after reconnecting, but a pending reply belongs to your old connection.

### Fund the network actors

**The REPL is already attached.** The first form shows the selected destination. Expect `:host "stud1.local"`, `:transport "udp"` and a distinct remote boot ID on the LAN. Check for `:resident true` when using `--station`. The local fixture reports `:transport "test"`. A failed LAN setup never falls back to the fixture. In the same window as your clock and simulation, try

```fennel
(. (c.network) :peer)
(c.deposit :uplink 400 :setup)
(each [_ a (ipairs [:nic :ipv4 :udp :application])]
  (c.refuel a :uplink 100 a))
(c.udp 7001 "Hello from Drawterm!")
(c.network)
(= (. (c.network) :boot) (. (c.display) :boot))
```

Expect `"HELLO FROM DRAWTERM!"` and `true`. The last form compares the boot identity recorded by the ledger for both services. You can compare `:pid` as well. [See the local fixture session](../build/display/udp-desktop.png).

* `:uplink` is a sponsor name you choose. The deposit adds 400 ms. The loop reserves 100 ms per actor and uses each actor's name as a distinct grant reference. On a saved desktop the deposit and named grants are retryable. For a **new** grant after a reboot, omit the final `a` in the refuel call to generate a fresh reference. Check `(c.balance :uplink)` first.
* The [guest application](../net/client-service.c), [UDP](../net/client-udp.c), [IPv4](../net/client-ipv4.c) and [NIC](../net/client-nic.c) actors build and check the exchange. On the LAN the [other guest's application](../net/service.c) echoes bytes on port 7000 and uppercases ASCII on 7001. The [Mac test peer](../storage/desktop-net.inc) offers the same operations locally. Payloads can contain 0–1,472 bytes. The session gives you one peer. You cannot address arbitrary LAN hosts from the prompt.
* **If the result is `{:pending true :status "pending"}`**, use `(c.udp)` to collect the reply later. A short wait in the shell leaves the desktop running. Silence alone tells you nothing about the other actor's budget. A lost reply can leave this one request pending until shutdown. Collection never sends another packet.
* If a local grant expires, the reply names the actor. For example, after checking the account, use `(c.refuel :nic :uplink 25)`. If `:pending` was true, collect with `(c.udp)`. Otherwise send the request again. Each client can have one outstanding request. Exiting settles the local drawing and network grants. A resident receiver settles independently.
* `(c.station)` lists the owner's network access. `(c.show :station)` reads the guest drawing providers' publications. A clock gets its own service view. Funding the NIC gives the clock no new rights.

The guest can still draw with a drained NIC grant, and UDP can still work with an empty compositor grant. Both depend on the scheduler group and the serial actor for console commands. The [verification notes](../VERIFICATION.md#one-desktop-and-network-boot) cover what we tested.

## Run your own program

From `keel-spark` on a [prepared Mac](#build-and-check), run

```sh
./display/terminal.sh --program display/sketch.adb
```

A clock appears above a sun moving over water. **The lower view is your program.** This preview is disposable. Use the [saved live desktop](#run-a-clock-and-a-simulation) to keep edits you make in the REPL. Press Return to read the sun's position from the guest. Then try the Space Station commands below. Press Ctrl-D on an empty line to close the session.

Open [sketch.adb](sketch.adb). Change the sun's color from `16#FFB650#` to `16#76E6CE#` and save. The number is hexadecimal red, green and blue. Press Escape to clear the prefilled line. To rebuild while the guest runs, enter

```fennel
(c.build :drawing "display/sketch.adb")
(c.kill :simulation)
(c.start :simulation)
(c.refuel :simulation :physics 50 :repaint)
```

To start your own file, copy it to `display/orbit.adb`, change both occurrences of `Sketch` to `Orbit` and pass that file to `c.build`. Use one lowercase file name matching the procedure. The launcher compiles your source and links a temporary AArch64 ELF. The normal physics program stays intact. Here you are replacing the sketch itself. To keep it running alongside a new actor, give the new actor its own surface.

### What did the launcher give me?

- **A place to run.** The guest loads your ELF as `:simulation`, in a different address space from the clock. Its `:program` binding names the `:drawing` Space. This launcher takes one trusted SPARK procedure with the [Canvas](live/canvas.ads) and [Space Station](live/space_station.ads) libraries. The guest has three drawing channels. [Add a UTC clock](#load-a-utc-clock-without-rebooting) while both programs run.
- **A place to draw.** The [desktop setup](../spaces/guest.lua) creates a drawing destination, binds the actor's local name `:surface` to it and connects the output. You can do the same with `(c.surface :lab)`, `(c.bind :simulation :surface :lab)` and `(c.present :simulation)`. The program draws into a 384 × 240 rectangle. Only the owner chooses its destination.
- **CPU time.** The guest deposits 500 milliseconds into the temporary guest account `:physics` and grants your program 150 ms of guest CPU. Sleeping costs no CPU grant. The clock and display have their own grants. `(c.display :simulation)` shows the remaining microseconds. If it runs out, `(c.refuel :simulation :physics 50 :next)` requests 50 ms. Pick a new reference for each new grant.
- **An input directory.** `Next_Frame` waits for work and gives you the inputs for one frame and a ticket. `Read (Inputs, "frame")` is this surface's frame number. Draw with `Clear`, `Box` and `Disc`, then `Publish` your picture with that ticket. The compositor checks it and the Mac draws it in the window. Edit between `Next_Frame` and `Publish`.

The [physics program](live/particles.adb) uses this same loop. Each ball keeps a position and a velocity. On each frame `Advance` moves the ball, applies the `gravity` input, bounces it off a wall or relaunches it from the floor. Those records live in the actor's private memory. Pausing preserves them. Killing and restarting the actor initializes them again.

### Watch a service through a Space

At the Fennel prompt, `c` is short for `cadet`. A service publishes **what it offers** in `:station` and **what it computed** in `:outputs`. These two Spaces live in the guest. Use the same commands you use for a quote or a program.

```fennel
(c.show :station)
(global sun (c.get :station :simulation))
(c.get :outputs :simulation)
(c.ask sun)
(c.history :outputs :simulation)
```

With the sketch running, `sun.service` is `"sun-x"`. Its value is the sun's horizontal position in pixels. Read it again while the sun moves. The clock publishes seconds. With the default physics demo, `:simulation` publishes the first ball's height above the floor. The key identifies the publisher's slot. The program chooses the service name, units and description.

The [sketch](sketch.adb) publishes with two SPARK calls. `Offer` runs once after startup. `Emit` runs after computing X and before publishing the picture.

```ada
Offer (Me, "sun-x", "px", "Sun position from the left");
-- Inside the drawing loop
Emit (Ticket, Word (X));
```

#### Kill and replace the provider

Continue in the same session. Each line below is a separate expression.

```fennel
(c.kill sun)
(c.get :station :simulation)    ; nil
(c.get :outputs :simulation)    ; nil
(c.restart :simulation)
(c.get :station :simulation)    ; still nil, no CPU credit yet
(c.refuel :simulation :physics 50 :again)
(c.get :station :simulation)    ; generation 2
(c.ask sun)                     ; nil, "stale"
(c.history :station :simulation)
```

The history shows `Create`, `Delete`, `Create`. A bare key follows the current provider. Saving a record pins a particular boot and generation. `(c.ask sun)` is shorthand for `(c.get :outputs sun)`. Before the first result it returns `nil` and `"pending"`. A saved record never grants permission to read the result.

A service that runs out of credit pauses. Its last published result remains readable. A final receipt for a kill or exit withdraws both records. The [CPU 0 scheduler](initial/desktop.adb) reports the end of the execution on a protected channel. The [SPARK registry](live/registry.adb) derives the key from the endpoint, closes the generation and rejects stale publications. Even after older events are compacted, its record of the closed generation remains.

#### Share the descriptions

```fennel
(c.bind :observer :work :station)
(c.run :observer :work (fn [s] (s.show)))
(c.capabilities :observer)
```

This hosted observer can read the descriptions. To grant access to results too, bind `:outputs` to another slot. These mounts are read-only. Only the corresponding guest provider publishes to its own key.

Both instances use the same [bounded Space implementation](../spaces/guest_spaces.ads) in the display actor. A read charges the display actor and leaves the providers asleep. `(c.snapshot :outputs)` gives the rows and cursor together. Each Space keeps a snapshot at `:cut` plus the last ten events across all providers. A reader behind the cut can resume from a new snapshot. It cannot recover evicted intermediate samples. These Spaces last one guest boot. The live profile has three publisher slots, one offer per execution and one unsigned value per completed picture. It does not yet support persistent storage, forks or merges of live publications.

### Ask the Space Station

The published offer tells you what an actor produces. To see what the actor can **read**, ask the running client for its input directory. The Mac prompt belongs to the owner.

```fennel
(c.station)                     ; owner overview, source "host"
(c.station :clock)              ; descriptions from the guest
(c.services :clock)             ; ["frame" "seconds"]
(c.services :simulation)        ; ["frame" "gravity"]
(c.describe :gravity :simulation)
(c.ask :simulation :gravity)    ; 1 pixel per step squared
(c.ask :simulation :seconds)    ; nil
(c.ask :simulation :cabbage)    ; nil
```

The guest's [SPARK compositor](live/compositor.adb) puts only the permitted **read-only values** and descriptions on each client's input page. The clock receives local seconds since midnight, sampled on the Mac. The simulation receives downward acceleration. Both get their own frame number. The [client library](live/space_station.adb) searches that page. Even a program that ignores the library has only its own mapped input. A missing name and a name private to another client produce the same empty answer. Zero is a valid reading. In SPARK use `Find (Inputs, Key ("seconds")).Name = Missing.Name` to check absence explicitly.

The inspection request wakes the chosen client and the compositor on their own budgets. It never requests a new drawing. An exhausted or retired client cannot answer. The console reports that state separately from a missing service. Restart changes the generation so a late query for the old client cannot run on its replacement.

Each client sees `:frame` and at most one extra input selected by the owner. Service labels and units fit in eight bytes each, descriptions in 32 bytes. There is no global catalog or independent registry process. [Saved namespaces and other guest profiles](../spaces/REPL.md#what-can-i-see) still have a hosted overview.

## Run a clock and a simulation

```sh
./display/terminal.sh --live
```

This opens the **saved live desktop** in `.cadet-live/` on the Mac and boots a native guest with [the default CPU count](../README.md#choose-a-cpu-count). Use `./display/terminal.sh --live --cpus 10` for ten CPUs. The Mac hosts the Fennel prompt and compiler. The guest runs the drawing actors, network stack, [persistent Spaces](#where-does-my-program-live) and [sponsor ledger](#who-pays-the-bookkeeper). You can start typing without a separate `c.connect` call.

Use `--live --fresh` for a disposable desktop, for example to repeat a tutorial with names you already used. `--program FILE.adb` always opens a disposable preview. With no arguments the terminal opens your separate `.cadet/` collection without a drawing guest.

### Fund an actor with the mouse

Click **Funding** above the prompt, or click the orange banner when drawing stops. The panel opens on the Mac, so it can restore an exhausted guest display. **Done** or **Esc** brings back your unfinished Fennel input.

1. Pick a running actor. **CPU left** shows its remaining grant. If everything is paused, choose `:display` first.
2. Use the arrows beside **Payer** to choose an account. **Available** is free credit, **Held** covers outstanding grants and **Spent** records settled charges. All figures are in milliseconds. **Refresh** reads the ledger again.
3. If the account needs credit, choose **Deposit to payer**, pick an amount and click **Deposit**. This funds the account once.
4. Choose **Grant to actor**, pick an amount and click **Grant**. A client with credit keeps its grant while the display is paused. After the display resumes, only unfunded or exhausted clients need a grant.

For example, **Grant 250 ms to :display** with `:desktop` selected has the same effect as `(c.refuel :display :desktop 250)`. For an exact amount outside the presets you can use the REPL. The [panel](panel.fnl) uses the [owner's Cadet session](funding.lua) and its `:desktop` ledger binding. Switching to the SQL guest or removing the binding disables the controls. A click for an old execution cannot fund its replacement.

### Reopen a saved clock

The guest reads a Space called `:desktop-boot` before the Fennel prompt opens. To see what will start next time, run

```fennel
(c.show :desktop-boot)
(c.bindings :utc)
```

The first form lists the programs for system services and the names of the drawing actors. The second shows where `:utc` gets its program, input and surface. If you already saved both `:zulu` and `:ns_utc` before upgrading, the installer sets `:extra` to `:utc` once. If the entry is missing, [create the clock](#load-a-utc-clock-without-rebooting) if needed, then enroll it as the desktop owner.

```fennel
(c.put :desktop-boot :extra :utc)
```

Close Drawterm with **Ctrl-D** at an empty prompt. Run `./display/terminal.sh --live --cpus 10` again. The guest follows `:ns_utc` to `:zulu`, `:unix-time` and `:sky`, checks the build inputs and loads your saved ELF. It requests up to 50 ms from `:time` after funding the local clock. Check the result with

```fennel
(c.display :utc)
(c.balance :time)
```

* If the clock loaded with no credit, [check the balance](#frame-rate-and-credit) and use `(c.refuel :utc :time 50)` when 50 ms is available. Revoking the owner's ledger binding disables all automatic funding.
* If a binding is missing, the surface is taken or the build is stale, the guest skips that drawing without charging it. Use `(c.where :zulu)` and `(c.text :zulu :source)` to inspect the saved program. For a changed source, run `(c.build :zulu)` after reviewing it. Then run `(c.start :utc)` and `(c.refuel :utc :time 50)` to start it now. There is no automatic rebuild.
* To stop future launches use `(c.remove :desktop-boot :extra)`. That choice survives compaction. To stop the current execution use `(c.kill :utc)`. You can still start it manually. Use `restart` only for a retired actor in this boot.

The optional third channel can name another drawing actor with valid bindings. It has the same limit and payer. The two standard drawing entries can be removed and restored under their original names. The five essential service entries select fixed installed programs. Keep those entries intact.

Each boot gets new actor identities, memory, pixels, Station offers and output samples. Closing the window settles active grants and returns unused credit. The guest bookkeeper commits the final charges before shutdown. Keel only sees the existing guest loading, scheduling and retirement operations.

### Try a desktop for one boot

Start with a working saved desk. Run `./display/terminal.sh --live` from the repository root. For a separate practice desk, use `./display/terminal.sh --live --desk practice` every time. Avoid `--fresh` here because it discards both disks on exit.

**Try a quieter desktop.** The boot Space maps drawing slots to actor names. Forking it copies those selections. Removing a row from the fork leaves the running simulation and the original plan alone.

```fennel
(c.fork :desktop-boot :quiet)
(c.remove :quiet :simulation)
(c.diff :quiet)
(c.boot :quiet)
```

Look for `:pending "quiet"`. Close with Ctrl-D at an empty prompt and reopen the same desk. The simulation should be absent. Any enrolled UTC clock stays. Inspect the plan with

```fennel
(c.boot)
(c.show :quiet)
```

Expect `:active "quiet"` and no pending trial. The next restart goes back to `:desktop-boot` automatically. To **keep** just this change, review `(c.diff :quiet)`, then use `(c.merge :quiet [:simulation])` and check `(c.show :desktop-boot)`. Restore the default with `(c.put :desktop-boot :simulation :simulation)`. Merging changes future boots only.

**See fallback work.** With the simulation enabled in the parent, try a nonexistent drawing actor in the fork. Reuse the fork you made above.

```fennel
(c.put :quiet :extra :missing)
(c.boot :quiet)
```

Reopen the same desk. Expect the original simulation back immediately. `(c.boot)` reports `:active "desktop-boot"`, `:rejected "quiet"` and `:detail "unknown actor"`. The guest skips the entire trial before issuing grants. The fork is still available to fix. A rejection report lasts for this boot.

**What is protected?**

* Only the desktop owner can select a direct fork. There is one pending selection. A new selection replaces it. `(c.boot :desktop-boot)` cancels it. Edit or compact either plan after selection and the guest rejects the stale request. Select again after making changes.
* The [guest collection actor](trial.inc) durably consumes the selection before [SPARK checks the drawings](initial/space_loader.adb). Missing bindings, conflicting surfaces, stale builds, invalid ELFs and changed system roles cause immediate fallback. If the guest crashes after consumption, the next boot uses the parent. A crash before consumption leaves the request pending.
* The parent is your known working **plan**. Keep it intact. Both plans share the current namespaces, programs, accounts and disks. Fork the program and actor too if you want independent edits. This cannot restore a damaged disk or roll back a shared edit. Normal CPU charges and [crash settlement](#who-pays-the-bookkeeper) still apply.
* A valid drawing with no credit waits for funding. A program that hangs after loading needs a restart to return to the parent. There is no runtime watchdog or automatic promotion.

### Where does my program live?

The desktop guest owns two private VirtIO disks. **`spaces.raw` holds your work.** It contains ordinary Spaces, namespaces, fork origins, deletion records, source text, compiler requests and executable bytes. **`sponsors.raw` holds CPU accounts.** Each disk has its own SQLite actor and address space. Closing Drawterm stops both actors. The next guest opens the same disks.

Try these after making the UTC clock.

```fennel
(c.where :zulu)
(c.where (c.namespace :utc))
(c.bindings :utc)
(c.get :zulu :elf-aarch64)
(c.reads :zulu :elf-aarch64)
```

The first two report `:source "guest"`, `:lifetime "persistent"` and `:volume "spaces.raw"`. A location like `guest://spaces/zulu` identifies a guest record. The third command explains how `:utc` finds its program, input and surface. The last two identify the saved image and the versions used to build it. With unchanged inputs, [reopening the clock](#reopen-a-saved-clock) requires no compilation.

**Who follows the bindings?** When you type `(c.start :utc)`, Fennel sends `start utc`. The renderer supplies the occupied surfaces and a channel generation. The [guest collection actor](resolve.inc) opens one SQLite read transaction and follows these records.

| Record | What the guest does |
| --- | --- |
| `ns_utc` → `:surface` | Checks that `:sky` is a drawing surface with no current writer. |
| `ns_utc` → `:input` | Selects the Unix time input for the compositor. An absent binding supplies only frame events. |
| `ns_utc` → `:program` | Opens `:zulu`, checks the versions used to build it and selects `:elf-aarch64`. An optional `:env` Space can override the requested architecture. This guest accepts AArch64. |
| `:zulu` → `:elf-aarch64` | Copies the immutable object into private guest memory before closing the transaction. |

The [SPARK loader](initial/space_loader.adb) reads that copy over private guest pages, validates the ELF and passes its fingerprint to the guest bookkeeper when you fund the clock. The reply names the program, image, input and destination. The executable stays in the guest throughout `start` and `restart`. The clock has no access to either disk.

The Mac still hosts the prompt, compiler, renderer and trusted controls. The [Fennel client](../spaces/collection.lua) replays journals for inspection and edits, including `bind` and `present`. QEMU still needs a first instruction and code to read the disks. The Mac supplies [one bootstrap](initial/pack.fnl) with Keel, the initial actor, scheduler and serial code, and the two user-mode SQLite services. It supplies the boot ID and launch profile. The [guest issuer](initial/desktop.adb) opens both disks, reads `:desktop-boot` and loads the compositor, four network programs and selected drawings from the collection. No desktop ELF travels over the console. Network actors still require explicit funding.

The [guest storage actor](collection.c) checks journal revisions, keeps objects immutable and commits each change before replying. A fork and its original snapshot commit together. A partial upload disappears on reboot.

**First install.** Under the volume lock, the [offline installer](install.fnl) writes the boot plan, system ELFs and missing defaults into a temporary copy, then replaces the disk. The installer and disk are trusted. A reserved name collision, insufficient space or dirty legacy journal stops the upgrade. For an interrupted legacy session, reopen and close it with the previous version first. Once formatted, the guest handles recovery. Rebuilding host files does not upgrade installed programs. There is no automatic system program updater.

**Upgrading and backing up.** Close the old window before launching this version. The [launcher](volume.fnl) imports old journal directories and hidden objects once, leaving the originals untouched. Later boots ignore those files. A missing disk with a provisioning marker stops startup. For a backup, close Drawterm and copy the whole collection. Restore both disks from the same closed session. The [reboot test](check-reopen.fnl) starts a new guest with just the two disks and the compiler disabled.

The prototype uses one MiB per disk, split between SQLite and its rollback journal. Each object or journal fits in 64 KiB. Compaction shortens a Space journal. Old immutable objects still occupy disk space, including those reachable from other forks. There is no automatic object reclamation yet. An oversized import or failed write reports an error.

### Stop the physics demo

Type `(cadet.kill :simulation)` and press **Return**. The simulation disappears. The clock and REPL stay live. Check with `(cadet.display :simulation)` and `(cadet.balance :physics)`.

- **Pause** with `(cadet.hide :simulation)`. One frame may finish, then the actor sleeps. Resume with `(cadet.present :simulation)`.
- **Terminate** with `(cadet.kill :simulation)` or `(cadet.kill :clock)`. Keel retires the execution context and the controller settles its final receipt. Repeating the command is safe. The namespace survives. A retired actor cannot present or receive another grant. Restart creates a fresh execution.
- **Exit** with **Ctrl-D** at an empty prompt. This shuts down the guest. The saved desktop reopens with `--live`.

### Move the clock or run two clocks

The upper pane shows `:watch` and the lower pane shows `:lab`. A **surface** is a destination that survives its writer. An actor calls its destination `:surface`. Binding that local name selects a destination. Presenting connects the running actor to it.

**To move the existing clock**, hide the simulation to free its destination while preserving its state. Change the clock's binding, then apply it to the running clock.

```fennel
(c.hide :simulation)
(c.bind :clock :surface :lab)
(c.present :clock)
```

The upper pane clears. The clock continues below on its existing grant. Move it back, then resume the simulation on its original surface.

```fennel
(c.bind :clock :surface :watch)
(c.present :clock)
(c.present :simulation)
```

**To run two copies of the same clock**, start with a fresh live desktop (`--live --fresh`). Leave the simulation on `:lab`. Create a new destination, fork the clock's namespace and redirect the copy's `:surface`. Both actors will read the same `:timepiece` program Space and local time input.

```fennel
(c.surface :sky)
(c.fork-actor :clock :clock2)
(c.bind :clock2 :surface :sky)
(c.start :clock2)
(c.refuel :clock2 :time 50 :second)
```

Each clock has its own memory, frame counter, CPU grant and Station entry. Compare `(c.display :clock)` and `(c.display :clock2)`. To free just the new channel for the UTC example, use `(c.kill :clock2)`. You can reuse `:sky`.

### Load a UTC clock without rebooting

In `./display/terminal.sh --live`, leave the local clock and simulation running. The guest has one free drawing channel. If you already created `:zulu` and `:utc`, [reopen them](#reopen-a-saved-clock) instead of repeating the forks.

**Why two forks?** Forking the program gives you a place to change the code. Forking the actor's namespace gives you a separate set of names for its resources. The new clock initially inherits the original bindings. Redirect `:program` to your build, `:input` to Unix time and `:surface` to a new destination called `:sky`. The original clock keeps all three of its bindings.

Enter these expressions at the Fennel prompt.

```fennel
(c.fork :timepiece :zulu)
(c.build :zulu "display/utc.adb")
(c.surface :sky)
(c.fork-actor :clock :utc)
(c.bind :utc :program :zulu)
(c.bind :utc :input :unix-time)
(c.bind :utc :surface :sky)
(c.start :utc)
(c.refuel :utc :time 50 :world)
```

- `build` imports [utc.adb](utc.adb) into `:zulu` and asks the hosted compiler for an AArch64 ELF.
- `surface` creates a named Space. You can make more names than there are visible panels. A third panel appears when an actor takes the route.
- `start` loads the bound ELF into its own address space with zero credit. It also connects the route. You only need `present` to move or resume an existing actor.
- `refuel` gives that execution up to **50 milliseconds of guest CPU time** from the `:time` account. `:world` identifies this request for retries. The two clocks have independent grants from the same sponsor.

Look for a blue face marked UTC below the particles. The Mac samples local and Unix time at the same instant. The [guest program](utc.adb) computes UTC seconds since midnight as `epoch mod 86_400`. The hours can match when your Mac uses UTC.

```fennel
(c.bindings :clock)     ; timepiece, local-time, watch
(c.bindings :utc)       ; zulu, unix-time, sky
(c.services :clock)     ; ["frame" "seconds"]
(c.services :utc)       ; ["epoch" "frame"]
(c.ask :clock :epoch)   ; nil
(c.show :outputs)
(c.display)
```

The owner chooses the extra input at `start`. The compositor supplies `:local-time`, `:unix-time` or `:gravity` through the actor's private page. An actor without an input binding sees only its frame number. A clock missing its time source exits on the first frame. Fix its binding, start it again and issue a new grant.

Wait a couple of seconds and run `(c.display)` again. You should see the same guest PID and higher frame counts for all three clients. To remove just the new clock, use `(c.kill :utc)`. Leave it running for the next example.

### Edit source with the hosted compiler

The **compiler runs on the Mac**. The live desktop binds your local `:compiler` name to `:gnat`, a Space on the guest disk serviced by a [host adapter](../spaces/compiler.lua). The adapter stages temporary source files on the Mac for GNAT and uploads the output before publishing its name. The Space holds the request and result. The cross-compiler, linker and display runtime are installed on the Mac. Forking the Space copies its data. Only the original mount has a running service, and only the trusted console can ask for a build. Editing a row never runs a command by itself.

After the UTC example, try changing the blue lettering. Fennel's `string.gsub` returns the edited text and a count. Bind the text to a name before saving it.

```fennel
(c.resolve :user :compiler)    ; target "gnat"
(c.show :gnat)
(c.show :zulu)
(global body (c.text :zulu :source))
(global edited (string.gsub body "91DDFF" "FFB650"))
(c.text :zulu :source edited)
(c.build :zulu)
(c.reads :zulu :elf-aarch64)
(= (c.get :gnat :result) (c.get :zulu :elf-aarch64))
```

The final expression should return `true`. The compiler's latest result and your program now refer to the same ELF. For source and executables, `get` and `show` return short object names. `text` reads or replaces the text behind a key. The fork initially shares immutable objects with its parent. An edit gives only the fork a new reference.

**Rebuild with `(c.build :zulu)` after editing in Fennel.** Passing a path again imports the file over your edited body. Neither form writes back to the Mac source file.

| Program key | Meaning |
|---|---|
| `:unit` | Lowercase Ada procedure name, for example `:utc` |
| `:source` | Procedure body, staged as `utc.adb` |
| `:interface` | Optional matching subprogram specification, staged as `utc.ads` |
| `:arch` | Target architecture, currently `:aarch64` |
| `:elf-aarch64` | Last successfully linked executable |

The UTC example uses a single procedure body. For a program with a separate specification, pass both paths to `build`, body first. To supply specification text from a Fennel variable named `spec`, use `(c.text :zulu :interface spec)`. Importing just a body clears an earlier specification. Each object fits in 1 to 65,536 bytes. The hosted [build script](live-build.sh) stages a fresh directory and links the fixed Canvas and Space Station runtime. This supports a single Ada entry unit. It does not build arbitrary package trees or run GNATprove on your edits.

The service records the latest request and result in `:gnat`. Each program keeps its own ELF. `(c.reads :zulu :elf-aarch64)` shows which versions of `:unit`, `:source`, `:interface` and `:arch` produced it. A missing `:interface` counts as an input, so adding a specification requires a rebuild. The read set excludes the Mac toolchain and runtime libraries.

The old clock keeps drawing during the build. Once the build succeeds, replace only the UTC actor. The letters should change from blue to amber.

```fennel
(c.kill :utc)
(c.start :utc)
(c.refuel :utc :time 50 :amber)
```

Use `restart` to replay the last accepted ELF and input instead. Both operations resolve the current surface. The Mac pays for compilation. The guest grant pays for execution. Use trusted source. You can also explicitly choose a prebuilt Cadet ELF with `(c.executable :zulu :aarch64 "path/to/actor.elf")`. This bypasses compiler provenance. The [guest loader](initial/images.adb) still checks the ELF layout. A rejected image leaves the previous program available for restart.

### If a new drawing doesn't appear

Use `(c.display)` to see the actors, their routes and remaining credit. A **surface** is a named destination. A **channel** is the private connection between a guest actor and the compositor. This profile has three channels regardless of CPU count. An actor name keeps its channel assignment for this boot so delayed receipts can be checked against its generation.

| What you see | What to do |
|---|---|
| `surface already in use` | Another actor draws there. Choose a different surface or hide the existing writer. |
| `full` from `start` | No eligible channel is free. Hiding keeps the channel. Retire a client you are finished with. A previously used name needs its original channel. |
| `unfunded` or `exhausted` | Refuel the named actor with a fresh reference. |
| `paused` or `:blocked-by "display"` | [Restore the shared display](#when-every-picture-freezes). The client keeps its own credit. |
| `failed` in `(c.get :gnat :result)` | Inspect `(c.text :gnat :diagnostics)`. The edited source and last good ELF remain in the program Space. |
| `source changed` | A program input has a newer version. Rebuild from the Space before calling `start`. |
| Old artwork after a rebuild | `present` moves a running execution and `restart` replays its old code. Use `kill`, `start` and a fresh grant to activate the new build. |

### Restart without rebooting

If you already stopped the simulation, enter `(cadet.restart :simulation)`, then `(cadet.refuel :simulation :physics 50 :again)`. The new actor starts from its initial particle positions. The clock keeps running.

To see what happens to a delayed message, start with a running simulation. Save its identity **before** killing it.

```fennel
(global old (cadet.display :simulation))
(cadet.kill old)
(cadet.restart :simulation)
(cadet.kill old)
(cadet.display :simulation)
(cadet.refuel :simulation :physics 50 :replacement)
```

The second kill returns `"stale"`. The replacement has the same name and a higher `:generation`. It starts at frame zero with no CPU credit. Pick a fresh grant reference each time. The first kill settles the old bill and returns unused credit. Reusing an old grant reference cannot pay the replacement twice.

A **name** such as `:simulation` targets the current execution of that actor. A **saved record** targets one boot and generation. Pass that record to `kill`, `restart`, `present`, `hide` or `refuel` when an operation might arrive late. It identifies the intended recipient. The console still supplies the authority. A name alone cannot distinguish a delayed command from a new one.

Restart resolves the surviving namespace's current `:surface` binding. You can bind a different free surface before restarting. A missing or occupied surface leaves the old execution retired. An active client returns `:active`. If the compositor has exhausted its grant, restart returns `:busy`. Refuel `:display` and retry. Use `restart` for the last program on that channel and `start` to resolve a fresh `:program` binding.

The [guest issuer](initial/desktop.adb) keeps the last accepted object ID and input per channel. The [loader](initial/space_loader.adb) replaces them only after [ELF validation](initial/images.adb) on a vacant channel. A failed start leaves the previous selection intact. Restart reads the current surface and reloads the pinned object even if you have changed the program or input. It waits for outstanding turns before changing bindings. On acceptance it installs a suspended child with a fresh identity, clears the channel's two pages, maps them with directional permissions and connects its notification ports. The new actor needs its own grant. The [SPARK compositor](live/compositor.adb) clears the prior picture, applies the selected input profile and checks the generation on each request and reply. The clients also check the ticket on the shared page. An old notification may wake a reader, but it cannot authorize an old frame.

### Frame rate and credit

The terminal requests up to 60 simulation updates per second. Guest and drawing time count toward that interval. When a frame runs late the terminal skips the wait, without queuing catch-up work. A clock alone needs only two requests per second. Reopen the terminal to pick up a change to this pacing.

To watch CPU placement and frame numbers, run this twice a moment apart.

```fennel
(c.display :simulation)
```

`:frame` counts pictures. `:last-cpu` samples the guest CPU of the actor's most recent completed turn, starting with the first frame update after it runs. CPU 0 runs the coordinator and the serial actor in separate address spaces. A single simulation runs on one worker CPU at a time and can move at the next turn. The sample tells you where work ran. To see two CPUs compete for the same queued turn, use the [headless race test](#build-and-check). Try `(c.hide :clock)` and later `(c.present :clock)`. The simulation keeps moving while the clock sleeps.

The [serial actor](initial/services.adb) handles input and output. When its 4 ms grant runs out, pictures and new commands can pause until the next 16 ms window. The interrupted transfer resumes automatically. Peers can keep running published work even if CPU 0's scheduler also exhausts its grant. New frames and user input still depend on CPU 0. If `:display` itself runs out, it needs a new grant. See [the difference between the two budgets](../kernel/initial/README.md#what-happens-when-serial-runs-out).

On a new live desktop the simulation starts with **50 milliseconds of guest CPU time** so you have time to type the example. It can take many minutes of wall time to spend that grant. When the label changes to **exhausted**, the last complete picture stays put. The clock keeps time and the prompt still works. Enter this to resume it.

```fennel
(cadet.refuel :simulation :physics 50 :second)
```

The arguments name the actor, the payer, a limit in milliseconds and a receipt reference. An early request returns `:active`. Try again after exhaustion. Up recalls the command for editing. Within one ledger epoch, an exact retry returns `:duplicate`. Changing the amount or recipient under the same reference returns `:conflict`. Use another reference or [close the epoch](#reuse-a-reference-without-replaying-a-grant).

| Actor | Output | Initial grant | Payer |
|---|---|---|---|
| `:clock` | Local time on `:watch` | 50 ms | `:time` |
| `:extra` (optional) | Saved drawing such as `:utc` | Up to 50 ms after `:clock` | `:time` |
| `:simulation` | Bouncing particles on `:lab` | 50 ms | `:physics` |
| `:display` | Validates and publishes the frame lists | 250 ms | `:desktop` |

**How much can `:time` give out?** Each sponsor gets an initial **500 ms once** in `.cadet-live/sponsors.raw`. A grant can be **1–250 whole ms**, up to the available balance. At first the local clock holds 50 ms, leaving 450 ms. A 50 ms UTC grant leaves 400 ms. Both clocks spend CPU only when running. Their grants stay held until exhaustion, retirement or shutdown. The next boot carries forward the actual charges and issues fresh grants up to the amounts above, limited by each account's remaining whole milliseconds.

- `(c.balance :time)` reports **nanoseconds**. Divide `:available` by 1,000,000 to get milliseconds.
- `(c.display :utc)` reports **microseconds** left on the current grant.
- `(c.get :ledger :time)` shows the account and its generation. In generation 1, `(c.deposit :time 500 :topup)` adds 500 ms once. In later generations append the generation number for a new deposit. Keep the original number when retrying. Use `refuel` to give credit to an unfunded or exhausted actor.
- If you lost the reply to that REPL deposit, `(c.receipt :time 500 :topup 1)` checks the [original outcome](../BUDGETS.md#did-my-deposit-go-through) after compaction or restart.
- The Funding panel records the generation when you open it. If someone compacts the account before you click Apply, the offer returns `stale`. Review the updated balance before deciding to deposit again. The guest creates the automatic `:initial` deposit only for an unfunded standard account in generation 1. Rebooting or compacting cannot top it up.

### Who pays the bookkeeper?

**The machine supplies a small independent reserve.** Even with every picture frozen and every sponsor at zero, the same guest can look up a balance and accept a deposit. Try this in Drawterm.

```fennel
(c.resolve :user :ledger)
(c.where :ledger)
(c.bookkeeper)
(c.balance :desktop)
(c.bookkeeper)
```

The first two calls show your binding and the guest Space. In `(c.bind-ledger :user :desktop)`, `:desktop` selects the service. In `(c.balance :desktop)`, it names the account that usually pays the compositor. A saved `:host` binding in Drawterm resolves to the desktop service for compatibility. The standalone REPL keeps its own hosted ledger.

`remaining_ticks / frequency` gives the bookkeeper's seconds left. Reading those counters costs the bookkeeper nothing. The balance query runs SQLite and consumes some of its CPU time. It starts with **1 ms**. If that runs out, the [issuer](initial/desk_book.adb) can grant **250 ms once per accounting operation**, just like the [resident Station](../sql/README.md#the-resident-station). Unused time carries forward. A second exhaustion in the same operation stops processing. The counter `recovery_grants` includes any recovery during boot. There is no timer that refills the reserve. Only trusted management and settlement can request it. Ordinary frames and UDP traffic cannot draw on it.

The [bookkeeper](desktop-book.c) runs SQLite in a separate guest address space. It owns the first VirtIO block device. The Mac supplies the console, disk file and random ticket bytes. The [guest](initial/image_digest.adb) computes SHA-256 over every ELF loaded from a Space. The [collection actor](#where-does-my-program-live) owns the second device and has independent credit. The ledger stores a fingerprint of each approved image. Reopening a program uses the executable in its program Space.

**On first launch with an older desktop**, Cadet copies the old `sponsors.sqlite` and its journal, checks it and creates `sponsors.raw`. Close the old window first. The old file stays untouched as a historical backup. No live desktop writes go there. Only one guest can own a volume. Keep the whole collection together, including `sponsors.provisioned`. If the disk disappears, restore it from a closed desktop backup. Cadet refuses to recreate it from stale balances. The one-MiB disk splits space between the database and rollback journal. Oversized imports and mixed clerk databases are rejected. Compact settled accounts before the database fills. A storage error stops accounting.

On a clean close, each final kernel receipt returns unused time. After a crash the next boot **forfeits each still-assigned hold in full once**. There is no reliable receipt for how much ran. A duplicate request cannot restart an actor. A reservation that never acquired a recipient survives. Recover it with the same `reserve` arguments, then use `give` or `surrender`. [Crash test](check-book.fnl).

### When every picture freezes

The Fennel prompt runs on the Mac. It can still list actors, describe a mounted Space and issue CPU grants. The **guest** actor `:display` asks clients for each frame and serves `:station` and `:outputs`. When it runs out of CPU time those operations stop together.

Click the [Funding panel](#fund-an-actor-with-the-mouse) or use `(c.display :display)` to check the shared actor. If it reports `exhausted` or `unfunded`, check `(c.balance :desktop)`. With 250 ms available, run

```fennel
(c.refuel :display :desktop 250)
```

Here `:display` is the actor and `:desktop` is its usual payer. Use a smaller whole number if less credit is available. If the account is empty, `(c.deposit :desktop 500 :more 1)` adds 500 ms once in generation 1. For a new deposit after compaction, use [the current generation](../BUDGETS.md#reuse-a-deposit-name). After refueling, check `(c.display)` for advancing frames and retry the Station read.

A client can have a `funded` receipt and still report `paused`. A newly loaded client can also return `busy` before the ledger considers its request. Look for `:blocked-by "display"` in either case. Clients with credit resume on the same grants. A reference already used for one recipient still belongs to that request.

### Reuse a reference without replaying a grant

Start in a disposable live window (`--live --fresh`) so the reference `:second` is unused. For a quick test, use `(c.kill :simulation)` followed by `(c.restart :simulation)` to start at zero credit. Here `1` is a millisecond of guest CPU time, `:physics` pays and `:second` names the request. The last argument pins the sponsor's **epoch**, a generation number stored in SQLite.

```fennel
(global old-epoch (cadet.ledger-epoch :physics))
(cadet.refuel :simulation :physics 1 :second old-epoch)  ; funded
(cadet.refuel :simulation :physics 1 :second old-epoch)  ; duplicate
(cadet.refuel :simulation :physics 5 :second old-epoch)  ; conflict
(cadet.compact-ledger :physics old-epoch)                ; busy while running
```

Wait for `(cadet.balance :physics)` to show `:held 0`. If compaction already returned `:compacted`, skip the first line below.

```fennel
(cadet.compact-ledger :physics old-epoch)               ; compacted
(cadet.refuel :simulation :physics 1 :second)           ; funded in the new epoch
(cadet.refuel :simulation :physics 1 :second old-epoch) ; stale
```

**Repeating a four-argument form starts a request in the current epoch.** To retry after a lost reply, save the epoch before sending and pass it again. The wire message always retains the epoch chosen by its sender. An old message with no epoch belongs to epoch 1. A saved actor record separately pins the recipient's boot and execution.

### Hand someone one CPU grant

`refuel` reserves and gives in one operation. To let another holder decide where to spend a fixed amount, split the steps. Start with an exhausted simulation.

```fennel
(global g (cadet.reserve :physics 1 :trial))
(cadet.balance :physics)       ; one more millisecond held
(cadet.give :simulation g)     ; funded
(cadet.give :simulation g)     ; duplicate
(cadet.give :clock g)          ; consumed
(cadet.surrender g)            ; consumed
```

A grant is **affine**. Its holder may give it once or give it up unused. `(cadet.surrender g)` **before** transfer returns the entire hold. A busy recipient returns `:active` and leaves the grant usable. After transfer, Keel meters the actor and the ledger settles its receipt. The holder cannot take that credit back. A fresh `(cadet.reserve :physics 1)` generates its own reference.

You can pass `g` as an argument to a hosted `cadet.run` callback without giving that actor access to the sponsor account. The callback can choose any live display recipient. A copy of the printed fields carries no authority. Two aliases to the original object share one right. Dropping the object leaves the durable hold in place. Repeat `reserve` with the same payer, amount, reference and epoch to recover an open grant in the same ledger.

These desktop epochs cover the compositor, drawing clients and network actors. The [guest SQL ledger](../sql/README.md#one-grant-one-recipient) keeps its own epochs for the driver and query actor. Compaction returns `:busy` while that sponsor has open display grants. Once they close, one transaction replaces old grant records, tickets and ELF fingerprints with accounting totals and advances the epoch. It keeps the total deposited and frees deposit names for reuse. It preserves other sponsors, other devices and clerk jobs. It refuses to wrap the counter. `(c.compact :ledger :physics old-epoch)` performs the same operation. Compacting an ordinary Space leaves the ledger alone. [Try a late deposit](../BUDGETS.md#reuse-a-deposit-name).

The [SPARK policy](../storage/grants.ads) checks the grant state and epoch. The [guest SQLite adapter](../storage/affine.inc) serializes claims and commits before dispatch. A crash between commit and delivery follows the same forfeiture rule. Replaying the request cannot issue a second allowance. The proof covers the decision functions. The database, transport and guest are tested together.

### Who may draw where?

The shell owns the routes. Binding a name selects a destination for the next `present`. Presenting it pins that route until another successful presentation or `hide`. A second writer cannot take an occupied destination. Try moving the simulation.

```fennel
(cadet.hide :simulation)
(cadet.surface :bench)
(cadet.bind :simulation :surface :bench)
(cadet.present :simulation)
```

Hiding withdraws the view immediately. One outstanding request can finish. Further drawing requests stop until presentation resumes. Explicit Station queries can still wake a hidden client. The actor keeps its state, last picture and credit. Rebinding or removing a name alone leaves the issued route intact. Hiding does not revoke the actor's private guest pages. Those mappings end with the guest.

The [CPU 0 scheduler](initial/desktop.adb) gives each client a read-only request page and a writable reply page. The addresses are identical in each actor, backed by different memory. Init shares the page pool with that scheduler. Among the drawing programs, only the [display actor](live/compositor.adb) can collect all three replies. It copies and validates each list before publishing, keeps the previous complete image if the next one is pending, and never takes a destination from a client. Each actor parks between turns. Keel's timer can preempt any of them and preserve its continuation for renewal.

The [clock](live/timepiece.adb) and [simulation](live/particles.adb) produce rectangles and discs in SPARK. The trusted [Mac adapter](live.fnl) supplies time, requests frames over the private QEMU serial channel and rasterizes those bounded lists for Drawterm. Sponsors pay for each drawing actor's EL0 execution. Each scheduler has its own 4 ms per 10 ms allowance. The serial actor and schedulers use board grants independent of the compositor's `:desktop` sponsor. The machine pays for kernel and host work, including compilation. The live guest shares its CPUs with the NIC and network actors. The compositor stays resident while individual clients can be replaced.

## Edit at the Fennel prompt

| Action | Effect |
|---|---|
| Return | Submit the current line. Fennel shows `.. ` for an incomplete expression. |
| Click a previous prompt line | Recall that line for editing. Press Return to run it. |
| Up or Down | Step through command history. |
| Left, Right, Home (Ctrl-A), End (Ctrl-E), Backspace | Edit the current line. |
| Ctrl-K, Ctrl-Y | Cut from the caret to the end of the line, then paste the last cut at the caret. |
| Escape or Ctrl-U | Clear the current line. |
| Page Up, Page Down or wheel | Scroll the transcript. |
| Ctrl-D on an empty line | Leave the shell and close the window. |

Try typing `(+ 20`, Return, then `22)` and Return. The result should be 42. Mouse selection is optional. The window supports line recall. Keep it at least 770 × 586 to see the images. The live desktop fits three panels by scaling the 384 × 240 drawings when needed. The separate landscape demo has two panels.

## Paint a landscape over vsock

Open a temporary desktop from the Keel checkout.

```sh
./display/terminal.sh --demo
```

**Press Return.** The demo leaves `(cadet.draw :artist :dawn)` at the prompt. A SPARK program running in Keel will repaint the upper view. The lower view belongs to a different binding. Try changing the last argument to `:night` or `:dusk`.

The left pane is the regular [Cadet Fennel shell](../spaces/REPL.md). Fennel makes a useful shell here because the things you inspect, change and pass to the next command are the same actors, namespaces and Spaces you program with. The window borrows a simple idea from Rio. Previous commands stay visible and you can bring one back for editing. The host runs the shell and draws its text. The two landscape images come from the guest.

### What is bound?

**A surface is a named destination for pixels.** Cadet records the destination as a Space with `kind = draw-v1`. The image lives in the terminal, separate from the Space journal. The name and the actor's binding can survive a restart. Draw again to restore the pixels. The landscape demo keeps two destinations in view. Opening a third replaces the oldest visible entry.

A **binding** gives an actor a local name for something. The actor's `:program` names a Space containing its executable. Its `:surface` selects where this launch can draw. You can redirect the output by changing one binding. You can also fork a namespace and leave the first actor alone.

For a blank, temporary session use `./display/terminal.sh --fresh`. For the saved collection use `./display/terminal.sh` with no arguments. The demo and fresh modes discard their collections when the window closes. Use one shell per collection.

First install the example program and create the two destinations.

```fennel
(cadet.painter)
(cadet.surface :sky)
(cadet.surface :harbor)
```

Give the artist its program and its first surface. An actor's first binding creates its namespace.

```fennel
(cadet.bind :artist :program :painter)
(cadet.bind :artist :surface :sky)
(cadet.bindings :artist)
(cadet.draw :artist :dusk)
```

The receipt should contain `{:pixels 92160 :surface "sky" :theme "dusk"}`. Now have a second actor run the same program on another surface.

```fennel
(cadet.fork-actor :artist :other)
(cadet.bind :other :surface :harbor)
(cadet.draw :other :night)
(cadet.bindings :artist)
(cadet.bindings :other)
```

Both actors have the same local slot. Only the second one points to the harbor. Remove its binding with `(cadet.remove :ns_other :surface)`. Its next draw is refused before boot. Bind it again to restore access. This check applies at launch. Changing a binding cannot withdraw an already submitted frame.

In a plain `./spaces/repl.sh` session the same commands open a standalone Drawterm window for three seconds per frame. No `cadet.connect` call is required.

### Follow one frame

1. The [hosted REPL](../spaces/guest.lua) resolves the namespace once and reads the immutable program object from the collection. The [launcher](host.fnl) checks the ELF and fills a reserved 32 KiB slot in a private copy of the boot image. This board accepts one read-only, position-independent AArch64 segment with entry zero and one palette argument. Rebuild [scene.adb](scene.adb) with `./display/build.sh`. To update an existing program Space, run `(cadet.executable :painter :aarch64 "build/display/scene.elf")`. Installing with `cadet.painter` preserves an existing image.
2. Your signed 9vz launcher starts a diskless, single-CPU Keel VM on Apple Virtualization with its console listener on port 9004. The [boot mapping](board.adb) assigns distinct EL0 roots, stacks and executable pages. The trusted device service alone gets PCI and DMA mappings. The [painter](client.S) checks that calling slot 2 fails, then uses its sole installed selector, slot 1.
3. The [SPARK scene](scene.adb) computes two pixels at a time. Each of 46,080 synchronous calls carries their colors in one register. Keel's existing [IPC dispatcher](../ipc/rendezvous.adb) supplies a fresh ticket to the passive service. The [SPARK service](surface.adb) calculates the row and column from that ticket, forces opaque alpha and emits a bounded libdraw `y` upload per row followed by a `v` flush.
4. The [SPARK VirtIO driver](virtio.adb) configures the VZ PCI device and split queues. The service connects to host CID 2, port 9004 and follows [VirtIO socket credit accounting](https://raw.githubusercontent.com/oasis-tcs/virtio-spec/master/device-types/vsock/description.tex). There is no TCP, Ethernet or QEMU relay on this path.
5. The 9vz console option gives [a small receiver](receive.fnl) the accepted stream on descriptors 0 and 1. It validates image zero, all 240 ordered rectangles, the alpha bytes and flush before acknowledging. The guest exits after the final reply. The launcher publishes only a complete frame from a successful boot. The [terminal](terminal.fnl) places that frame in the named rectangle, then sends the composed window through the [local 9P client](../net/screen.fnl) to Cocoa Drawterm with `-D`. The guest never receives a host path, keyboard, clipboard or general 9P session.

### Landscape boundaries and costs

This is the [split-address-space IPC board](../mmu/README.md) on Apple Virtualization. Each draw boots a fresh guest. The [multicore QEMU board](../net/STACK.md) and its persistent SQLite sponsors remain separate. The two IPC participants share the original finite test allowance charged on traps. Device completions are polled during a frame. The host imposes an eight-second VM deadline. The host supplies a trusted service and owns surface placement. Its VZ PCI mappings are broad and there is no additional DMA isolation for an untrusted driver.

The landscape program, surface service, PCI setup, queues and protocol logic are SPARK. AArch64 assembly handles the entry points, supervisor calls, MMIO register widths and barriers. Host-side Fennel, Lua and Objective-C handle the REPL, window and launch. There are no drawing, socket or terminal system calls in Keel.

## Build and check

Start with the [source checkout and Apple tools](../README.md#reproduce-on-apple-silicon). `./fnl` bootstraps the [checkout runner](../host/README.md). For the networked desktop, install [QEMU](https://formulae.brew.sh/formula/qemu) with `brew install qemu` if needed. The launcher looks for `qemu-system-aarch64` on your path. Only the landscape profile needs 9vz. Use `NINE_VZ` to override `~/srcs/9vz/9vz`.

```sh
./tools.sh
./display/live-build.sh
```

Build the graphical client below. Then open a saved local desktop with `./display/terminal.sh --live --desk practice`. No remote peer is required. Close with Ctrl-D at an empty prompt.

### Build the Cocoa Drawterm fork

Cadet uses [Leimy's Drawterm fork](https://github.com/Leimy/drawterm/tree/leimy). The Mac [opens a private socket pair](../net/screen.fnl) and runs Drawterm with `-D` and a temporary root. This mode exports graphical devices directly over 9P on the inherited stream. The Mac terminal uses them to display pixels and read input. The guest receives neither a general 9P connection nor access to the Mac's filesystem. The headless Station needs no Drawterm.

The `leimy` branch includes graphical `-D` support starting with [`d874889`](https://github.com/Leimy/drawterm/commit/d874889eb3b438c2f31e91915cf5e4d0a1763c1f). To reproduce the tested Cocoa build, run these commands from the Keel repository root with a fresh build directory.

```sh
git clone --branch leimy https://github.com/Leimy/drawterm.git build/drawterm-cadet
git -C build/drawterm-cadet checkout --detach d874889eb3b438c2f31e91915cf5e4d0a1763c1f
CONF=osx-cocoa make -C build/drawterm-cadet -j4
CADET_DRAWTERM="$PWD/build/drawterm-cadet/drawterm" ./display/terminal.sh --check-live
```

The launcher checks `CADET_DRAWTERM`, then `build/drawterm-cadet/drawterm`, then `~/srcs/drawterm/drawterm`. To select your own build, set `export CADET_DRAWTERM="$HOME/srcs/drawterm/drawterm"`. If the 9P handshake fails, check that the binary's usage lists uppercase `D`. Ordinary Drawterm and its text-only `-9` mode cannot provide this display.

### Check the desktop

```sh
./display/live-build.sh     # single-actor kernel, EL0 bootstrap, storage worker and three ELFs
./fnl display/check-initial.fnl  # headless TCG suite on 4 and 36 CPUs
./fnl display/check-initial.fnl --outage tcg --cpus 10  # just the scheduler race
./kernel/initial/prove.sh   # single-actor kernel and EL0 desktop services
./spaces/repl.sh --build
./storage/prove.sh          # shared SPARK grant policy
./fnl display/check-collection.fnl hvf 4  # interrupted uploads and stale journals
./fnl display/check-book.fnl hvf   # import, reserve, crash and reboot
./fnl display/check-grants.fnl hvf  # or tcg
./fnl display/check-live.fnl hvf    # or tcg
./display/terminal.sh --check-live
./fnl display/check-trial.fnl hvf # fork, crash, fallback and selective merge
./fnl display/check-boot.fnl hvf  # automatic startup from the two disks without a shell
./fnl display/check-reopen.fnl    # saved clock, compiler blocked, funding controls
./display/terminal.sh --check-live --program display/sketch.adb
./display/build.sh          # landscape board
./display/prove.sh          # drawing actors, compositor and landscape board
./fnl display/check.fnl
./display/terminal.sh --check
```

The [scheduler race](initial/outage.adb) forces CPU 0 to run out of scheduler credit and CPU 1 to park. Look for a stolen continuation, at least one lost claim, seven more turns and one answer of 42. The winning CPU can vary. `--outage hvf` runs the same test under hardware virtualization. [Proof and test scope](../VERIFICATION.md#desktop-work-stealing) explains how this differs from losing a CPU mid-turn.

[Guest checks](check-live.fnl) exhaust each startup actor, verify independent progress, compare the resumed simulation with an uninterrupted replay, restart both clients and check the SQLite receipts. The regression sends a stale kill, grant, Station query and four frame requests while the new client is funded. Its frame count and credit must stay unchanged until a correctly addressed request arrives. The [compiler and grant checks](check-grants.fnl) run the [Fennel build example](load.fnl) and drive both clocks through UTC midnight. `--check-live` compares the three displayed pictures with the guest drawings, saves a [local screenshot](../build/display/three-surfaces.png) and checks the lettering after a source edit.

The [landscape tests](check.fnl) exercise malformed frames, ELF layout, forked namespaces, compaction, removal and reopening. The window test submits actual Fennel forms, checks multiline Return, repaints one destination, compares both rectangles with the guest buffers and reads back the entire screen through `/dev/draw`. See [the last verified frame](../build/display/terminal.png) and [proof scope](../VERIFICATION.md#drawing-over-vsock).
