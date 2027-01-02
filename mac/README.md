# Cadet for Apple silicon

[Cadet.app · Preview 7](https://github.com/Leimy/Cadet/releases/download/v0.1.0-alpha.7/Cadet-arm64.zip) · [Cadet Station.app](https://github.com/Leimy/Cadet/releases/download/v0.1.0-alpha.7/Cadet-Station-arm64.zip) · [Verify and install](../release/README.md)

Open Cadet on Apple silicon with macOS 15 or later. The clock and simulation run in one Keel VM. Preview 7 opens **Keel guest** on the regular desktop. **Mac tools** runs as your Mac user. Use trusted code in both prompts.

| I want to… | Start here |
|---|---|
| Try Spaces | [Type the examples](../Getting%20Started.md) or [edit a quote in a window](#edit-a-space-in-a-document-window) |
| Watch workers draw | [Raytrace Orbit](#raytrace-orbit) or [zoom into Mandelbrot](#watch-a-mandelbrot-space) |
| Change a program | [Save a calculation](#save-your-own-calculation) or [edit the clock](#keep-an-edited-clock-across-boots) |
| Get unstuck | [Resume a drawing](#if-a-drawing-stops), [restart a driver](#when-a-driver-dies) or [back up the desktop](#what-persists) |
| Connect another Mac | [Pair a rendering worker](../linda/README.md#pair-a-worker-station) or [send UDP from Fennel](#talk-to-a-station) |
| Upgrade Keel in a running VM | [Kernel lab](WARM.md) with temporary disks and the same Fennel prompt (source build) |
| Look under the hood | [Where code runs](#where-code-runs) · [Build and test](#build-and-test) · [Optional Studio](#optional-single-frame-studio) |

## The guest prompt

On the regular desktop, look for **Keel desktop actor**. Click **Guide** or enter `(c.help)`. **Actors** calls `(c.display)` for a read-only snapshot of the running desktop. Try this one line at a time.

```fennel
(c.use)
(fn twice [n] (* 2 n))
(twice 21)
```

Quit with Command-Q. Reopen the same app and enter `(twice 21)` again. You should get **42**. [Fork the prompt and merge two related functions](../README.md#fork-a-fennel-environment-in-the-guest).

The guest saves named function source and your choice of environment. It rebuilds functions on boot. Temporary values, transcripts and running computations disappear. There is room for `:repl` and one fork, each with 1,024 bytes for names, source and framing. Use `(c.show :repl)` to list definitions. `(c.reads :lab :title)` shows the helper source that `title` depends on in `:lab`.

Each submitted line gets up to 100 ms of interpreter CPU under the desktop controller's policy. This allowance is independent of drawing sponsors. If a loop stops the prompt, reopen the app and check your saved functions. A save may have committed before the reply. **Mac tools** remains available.

The selector keeps separate histories, drafts and transcripts during a session. **Spaces** and document actions select **Mac tools**, which starts the hosted owner session on demand. Use that side for the examples below, including drawings, funding, the compiler and documents. Guest input never falls back to Mac evaluation.

## Choose a desktop

**Guided tour** opens a temporary guest. Press Return at an empty prompt or click **Run step**. You can try your own commands between the [15 steps](Tour.fnl). Closing the window or clicking **Finish tour** discards those edits. From Terminal, launch it with `/Applications/Cadet.app/Contents/MacOS/Cadet --tour`.

**The regular desktop saves changes.** Open **Spaces** to see the names available to you. **Open** shows values, **Info** describes the Space and **Fork…** prepares a working copy. Replace the suggested name and press Return. **Actors** inspects running drawings. **Guide** prints examples. Up and Down recall commands.

Try these at the regular desktop’s **Mac tools** prompt.

```fennel
(c.display)
(c.get :station :simulation)
(c.get :outputs :simulation)
(c.bindings :clock)
(c.balance :physics)
```

Repeat `(c.display)`. Look for the same `:boot` and `:pid` with advancing frame numbers. The app starts with four virtual CPUs. To choose 4–16 within your Mac's limit, quit first and run the executable from Terminal.

```sh
CADET_CPUS=6 /Applications/Cadet.app/Contents/MacOS/Cadet
```

## Edit a Space in a document window

Choose **Spaces → New quote example**. In the regular desktop each example makes a saved `sample-prices` and `sample-quote` pair, adding suffixes to avoid existing names. In **Guided tour** the same experiment uses temporary disks.

![Quote review with a changed rate, a deleted note and a stale total](document.png)

1. Select **total**. The clerk used 7 units at 6. The parent now charges 8. The value 42 is stale. The note was deleted in the parent. Neither field has a publish checkbox.
2. Click **Recompute in new fork…**. Read the saved function. Leave the sponsor as `billing`, grant 5,000 Lua instructions and click **Run once**. The new draft shows 56 and reports the cost. Your old draft stays open with 42 and its private memo. Recomputing only saves a draft.
3. In the new window, choose **Add field…** and give `comment` the value `private`. Check only **total** in the Send column. Click **Publish selected**.
4. Click **Open parent**. Expect 56 and no comment or deleted note. The comment lives in your new draft. The older memo is still in the original draft.

For your own data, choose **Spaces → name → Open** and use the **Fork…** button inside the window. Enter a fresh name. Double-click an editable field or use **Add field…**, **Edit…** and **Remove…**. Saving edits updates the fork immediately. Values are integers or single tokens up to 240 characters. The window shows each field at fork time, in the parent now and in the draft. Read-only views include live outputs, actor namespaces and the ledger. Use the [compiler workflow](#keep-an-edited-clock-across-boots) for source text.

**Refresh** reloads current values. The window checks both revisions before a write. A changed parent or fork requires a fresh review. Publishing calls the same per-field merge as `c.merge`. There is no all-or-nothing transaction across fields. A checked deletion removes that field in the parent. A deletion made by the parent blocks an older fork's attempt to restore the field.

### Save your own calculation

Type these lines in the Fennel prompt. Use fresh names if needed.

```fennel
(c.new :stock)
(c.put :stock :delivered 19)
(c.put :stock :used 4)
(c.define :stock :remaining "(fn [s] (- (s.get :delivered) (s.get :used)))" :manual)
(c.fork :stock :counts)
```

Open **Spaces → counts → Open**, select **remaining**, then click **Recompute…**. Choose `audit` as sponsor and enter **1**. The run exhausts its allowance and saves no answer. Try again with **5000**. Expect **15**. Inspect what was paid and what the answer depends on.

```fennel
(c.formula :counts :remaining)
(c.reads :counts :remaining)
```

The same two actions at the prompt are `(c.fund :counts :remaining :audit 5000)` to add instructions and `(c.recompute :counts :remaining)` to spend them. If credit remains, **Add instructions** defaults to zero. Running again consumes the existing balance. Opening a document never executes its formula.

Now try changing just the function in the parent. Suppose one item was returned.

```fennel
(c.define :stock :remaining "(fn [s] (+ 1 (- (s.get :delivered) (s.get :used))))" :manual)
```

**Refresh** the draft. Its answer is stale because the version of `_calc-remaining` changed. **Recompute in new fork…** shows the replacement function and asks for a fresh grant. Run it to get 16. The old fork still has 15. Publish only the reviewed result. If you edit inputs in the draft, publish those inputs first. A function installed only in a fork can be tried locally. To share the result, define the function on the parent and compute in a new fork.

**Who pays?** The hosted owner authorizes a named allowance for one Space, output and function version. It counts Lua instructions on your Mac, including tracked reads. The sponsor name identifies this grant. It cannot debit a native guest account. The source, output and read versions persist in the guest. A fork, replacement definition or new session starts without spending authority. A failed run still costs instructions and retains the prior value. Manual outputs stay visible for comparison. Automatic formulas omit `:manual`, hide pending values and keep their caches private.

Use trusted functions of up to 120 bytes that return an integer or token. The function receives a read-only `s.get` view. Compilation and storage are outside the meter. This experiment provides no sandbox against hostile source. The [example](quote.fnl) keeps the nonnegative price and overflow checks in its own Fennel. The [architecture guide](../ARCHITECTURE.md) follows a click through the Mac, guest and microkernel.

The [AppKit window](document.inc) uses a [session adapter](document-session.inc) to send commands to the [existing owner session](documents.lua). It shares the REPL's serialized path to the guest collection. The hosted calculation uses the existing input tracker. Keel receives no new system calls, desktop policy or privileged code.

## Raytrace Orbit

Choose **Spaces → Raytrace Orbit…** on the regular desktop. Choose **fourth** to add a sphere. Choose **relit** to move the light instead. **This Mac** uses eight SPARK workers. **Both Macs** adds 32 on a [paired Station](../linda/README.md#pair-a-worker-station). Upgrade that worker once from the same build for the new scene format.

The first run creates `:scene` and a saved fork under the chosen name. Later runs use your edits. The left image shows the fork's immediate parent. The right shows the fork. Try these on the **original desktop** after rendering `fourth`.

```fennel
(c.show :scene)
(c.diff :fourth)
(c.show (c.get :fourth :object-moon))
```

Each `object-*` entry names another ordinary Space. The new sphere has its own coordinates, radius and material. Here's how to make your own comparison with a silver sphere. Pick unused names for the two new Spaces.

```fennel
(c.fork :scene :extra)
(c.sphere :moon 2650 8450 0 1536 :ice)
(c.put :extra :object-moon :moon)
```

Enter `extra` in **Scene fork** and render. Try `(c.put :moon :x 5000)` and render again. To remove it from this scene, use `(c.remove :extra :object-moon)`. The Space `:moon` survives. To share the addition, publish the link with `(c.merge :extra [:object-moon])` before removing it.

**Forking a scene copies its links.** Editing a shared sphere changes every scene that names it on the next render. To change the brass sphere only on the right, fork the sphere too and replace one link.

```fennel
(c.fork (c.get :scene :object-1) :silver)
(c.put :silver :material :ice)
(c.put :extra :object-1 :silver)
```

`c.sphere` creates an ordinary Space with `:kind :sphere` and the five fields below. See `(c.describe :sphere)`. All lengths use 4096 ticks per world unit. The starter brass sphere has radius 4096.

| Argument | Values |
| --- | --- |
| x, z | −8192 through 8191. Positive x goes right. Positive z goes away from the camera. |
| y | 0 through 16383, measured up from the floor |
| radius | 1 through 4096 |
| material | `:brass`, `:lagoon` or the more reflective `:ice` |

Use integers and up to **256 object links per scene**. The floor and sky are built in. Colors, reflections and shadows are computed in the guest. For lighting, try `(c.put :relit :light 6)` after creating `relit`. Light positions run from 0 (left) to 12 (right). Camera distances run from 7 (near) to 12 (far).

The first time an older Orbit scene is rendered, the desktop fills in the missing starter slots, preserves any added links and marks the scene `:objects :linked`. Keep the marker when removing all the links to leave the stage empty. If you create a scene by hand, set `:stage :orbit`, `:light`, `:camera` and `:objects :linked` before forking.

For a larger example, enter **orrery**. On first use the desktop saves 217 ordinary sphere Spaces in three rings around a central sphere. It names the parent `rings` if available, forks it as `orrery`, forks the center sphere, switches that copy to ice and moves the light. Find individual objects in **Spaces → Orbit beads**. The first run takes longer while the desktop saves the objects. Use the original desktop to inspect or edit them.

```fennel
(c.get :orrery :object-001)
(c.show (c.get :orrery :object-001))
(c.put (c.get :orrery :object-001) :radius 2300)
(c.diff :orrery)
```

Render `orrery` again. Only the fork's center shrinks. The other 216 links are shared. To experiment with a new scene, try `(c.fork :orrery :experiment)`. A desktop Space has an eight-event journal tail. If a series of edits fills it, run `(c.compact :experiment)` on the Space you're editing and retry the edit.

**What gets rendered?** Each run saves a snapshot of both scenes in a new image Space. Later edits apply to future renders. In the temporary desktop try `(c.get :render :image)` to see the frozen settings. The workers read them over UDP, sample each pixel 256 times and use a bounding volume hierarchy to skip groups of spheres. Each worker can start its next tile as soon as it finishes one. The guest [gathers completed tiles](../linda/README.md#independent-workers-and-projected-tiles).

**How do I come back?** Choose **Spaces → render → Open** to catch up. For offline playback, choose **Open saved image…** and select `Orbit.tiles` in the run directory under `~/Library/Application Support/Cadet/Images`. Keep `Workers.json` beside it for the timeline. **Replay** reads saved tiles without starting workers.

**What if the worker disappears?** Reopen Cadet and [Cadet Station.app](../linda/README.md#pair-a-worker-station). For new **Both Macs** images, the worker’s [SPARK actor](../linda/reconcile.adb) [reconnects and sends saved tiles](../linda/README.md#recover-a-paired-workers-tiles) over UDP. Work reassigned to the laptop stays there. Check `peer.receipt` in the image directory. Recovery repairs the parent Space. The exported image can still be incomplete.

**Version and recovery details.** Both Macs keep [child Spaces](../linda/README.md#reopen-a-child-space) on disk. The Station uses a native carrier and signed VM helper. The desktop uses a Fennel helper. Closing it pauses retries. Neither app installs a login service. This build expects `permitVersion` 4, `paintVersion` 7, `mergeVersion` 2 and `rejoinVersion` 2. Older images can use manual recovery.

[Rendering, results and test commands](../linda/README.md#orbit)

## Watch a Mandelbrot Space

Use the [current build](../linda/README.md#live-image-space). In the regular desktop choose **Spaces → Paint Mandelbrot…**.

- **This Mac** starts eight SPARK workers. No network setup is needed.
- **Both Macs** adds 32 workers. [Pair a second Mac](../release/README.md#pair-a-second-mac) with the installer in Cadet.app. Use its paired name, for example `stud1.local`. The app uses direct TCP for live rendering and UDP for reconnecting guest data on a trusted LAN. The UDP actors [authenticate each other and encrypt Space data](../linda/README.md#encrypted-guest-traffic). On first pairing, sign in to both Macs so the VM helpers can use the login Keychain. Each guest creates its own [encrypted identity Space](../linda/README.md#the-identity-space). The public key in the Station window stays the same across guest restarts. Compare it with the installer’s worker identity. Job control, size and timing remain visible. Update both apps together. A reboot opens a fresh session and can recover saved tiles. This applies only to the paired worker path.

A temporary Cadet desktop opens beside yours. Each run gets a private SQLite Station on this Mac. Apple Virtualization runs every guest. The separate **Cadet Station** app boots the worker guest. [Pairing](../linda/README.md#pair-a-worker-station) uses SSH once. The worker guest verifies a job permit before loading a job. Each guest checks its peer against the key saved at installation. The Mac control channel still gates access to the VM and its disks. The desktop supplies the image Space ID and an authenticated return route. It needs no SSH access to start work.

The window fills in automatically. Choose **Show workers** to see the worker number on each rectangle. Teal marks local results and orange marks the second Mac. Click a tile to see its ticket and revision. Drag the slider back, then choose **Latest**. Closing just the image window leaves the desktop subscribed. Reopen it from **Spaces → mandelbrot → Open**.

**Drag across the image to zoom.** The rectangle keeps the canvas proportions. Release, then choose **This Mac** or **Both Macs**. The workers sample that part of the fractal again at 640 × 480. The result gets its own Space and window. Try another drag in the new image, up to 1,024× overall. This also works on a saved image. The earlier picture stays intact.

After completion, choose **Worker timeline**. Each bar covers one worker’s tile calculation. Compare the peaks with the average across the whole job. Blank stretches include waits for reservations, other workers and durable batches. Each guest uses its own elapsed clock. **Replay** displays stored tiles in revision order at a fixed pace, with no computation or worker grant. A few tiles can become visible together during a live run. Each remains individually inspectable. Keep `Workers.json` beside `Mandelbrot.tiles` for the timeline in saved documents.

Try these at the temporary prompt.

```fennel
(c.info :mandelbrot)
(c.get :mandelbrot :image)
(c.get :mandelbrot :tuple-1)
(c.network)
```

`:completed` counts published tiles. `:image` describes the canvas. Its `:view` holds `:left`, `:top` and `:span` as fractions of `:grid`. The magnification is grid divided by span. `:tuple-1` is the top left rectangle. It reads as `nil` until published, then contains the worker, revision, index and 1,280 palette indices. This read-only view omits pending claims. The same boot ID in `(c.display)` and `(c.network)` identifies the observing guest. The startup form deposits 800 ms into the temporary guest’s `:viewer` account and gives 200 ms each to `:nic`, `:ipv4`, `:udp` and `:application`. This desktop reserves its single outstanding UDP request for following the Space. Your regular sponsor ledger is untouched.

The [controller](image.lua) issues read requests on port 7002 through the guest NIC. It pins the Space ID and records the layout and accepted results in revision order in a private session file. AppKit and Fennel both read that file. The [native window](image.inc) maps the indices to colors. No rendering or network policy lives in Keel. A stopped stream preserves the tiles already seen. Reopen the guest volume after the worker command finishes to read the final image.

For an offline copy, choose **Spaces → Open saved image…** and select `Mandelbrot.tiles` inside the newest `m-…` directory. Desktop runs save automatically in `~/Library/Application Support/Cadet/Images`. For command-line runs use Command-Shift-G in the chooser to enter the printed path. This opens a read-only replay without attaching to a Station or adding a REPL binding.

## Talk to a Station

**The Fennel Station handles REPL networking.** For two-Mac rendering, use the [worker Station](../linda/README.md#pair-a-worker-station) instead. The downloaded app includes the client. A Station owner can [install or upgrade the receiver](../net/PAIR.md#keep-a-station-running) on a second Mac. Preview 3 requires the older Python receiver.

A normal double-click keeps the desktop offline. To add a NIC, quit the app first. With the Station running and key-based SSH working, launch the installed app from Terminal. Replace `stud1.local` with your Station’s hostname.

```sh
CADET_CPUS=10 /Applications/Cadet.app/Contents/MacOS/Cadet --station stud1.local
```

Omit `CADET_CPUS=10` for four CPUs. For a local build, use `./build/mac/Cadet.app/Contents/MacOS/Cadet` from the checkout root. The app uses your existing SSH configuration in batch mode. Both Macs need IPv4 UDP connectivity. The guest and Station keep their own CPU budgets. Select **Mac tools** to enter the network commands.

```fennel
(. (c.network) :peer)
(c.deposit :uplink 400 :first-link)
(each [_ a (ipairs [:nic :ipv4 :udp :application])] (c.refuel a :uplink 100))
(c.udp 7001 "Hello from Cadet!")
(c.udp 7000 "echo this")
(c.network)
```

Expect `"HELLO FROM CADET!"` and `"echo this"`. Compare the local `:boot` with `(c.display)`. The remote boot and CPU count are under `:peer`. Look at `:nic_irqs`, `:frames` and each actor's `:spent_ticks` to follow the work.

The deposit gives a sponsor called `:uplink` 400 ms of CPU time. Each actor starts at zero and receives 100 ms. The deposit name identifies one payment across reboots. Check `(c.balance :uplink)` and choose a fresh name for another payment. A new boot needs new grants.

One request can be outstanding. For a pending reply use `(c.udp)` to collect it before sending another. An unfunded sender needs credit first. A lost UDP packet and a stopped receiver can both leave a request pending indefinitely. Check `(. (c.network) :peer)` for a failed link. Quit and relaunch to attach again. This client supports the two UDP services above, with 0–1,472 payload bytes. Space reconciliation still uses the [other desktop](../display/README.md#work-offline-with-a-station-space).

[The VM helper](station.inc) attaches an Apple VirtIO network device to a datagram socket. SSH establishes the route and keeps it alive using the existing remote Station service. Authenticated UDP carries Ethernet frames directly over the LAN. **Payloads are visible on the network.** Use a trusted LAN and test data. The remote service runs [Fennel](../net/resident.fnl) with the interpreter shipped by the [Station installer](../net/PAIR.md#keep-a-station-running). Update both ends together. The client needs neither Python nor QEMU.

From a built checkout, for a repeatable test with disposable local disks, run `./mac/station-check.sh stud1.local`. It spends a small amount of the existing Station's grant, verifies an unfunded send, exercises both services and restarts the console driver mid-session.

## If a drawing stops

Read `(c.display)`. Each actor spends CPU time, measured in microseconds under `:remaining_us`. Grants are in **milliseconds**. If all the drawings say `:paused`, check the shared display first. The hosted prompt keeps working when a guest actor runs out of CPU.

```fennel
(c.refuel :display :desktop 250)
(c.refuel :simulation :physics 50)
(c.refuel :clock :time 50)
```

Use a line when that actor needs a grant. Omit the transaction name for a fresh request. Use `(c.balance :desktop)` or `(c.balance :time)` to check the sponsor. For an intentional stop, try `(c.kill :simulation)`, then `(c.restart :simulation)` and give the new execution its own credit. The clock keeps its original execution.

## Keep an edited clock across boots

Use fresh names on the first run. The first build downloads and verifies the AArch64 GNAT archive (about 128 MB). The compiler runs on the Mac. The original `:timepiece` stays intact.

```fennel
(c.fork :timepiece :zulu)
(c.build :zulu "display/utc.adb")
(global body (c.text :zulu :source))
(c.text :zulu :source (string.gsub body "91DDFF" "FFB650"))
(c.build :zulu)
(c.reads :zulu :elf-aarch64)
```

The second build uses the saved source and makes the UTC lettering amber. Read `(c.text :gnat :diagnostics)` if a build fails. The guest checks the executable's input versions before launching. Now give a new actor its own program, drawing surface and time input.

```fennel
(c.fork-actor :clock :utc)
(c.surface :world)
(c.bind :utc :program :zulu)
(c.bind :utc :surface :world)
(c.bind :utc :input :unix-time)
(c.start :utc)
(c.refuel :utc :time 50)
(c.put :desktop-boot :extra :utc)
```

Quit with Command-Q to settle grants. Reopen the app. The guest reads the saved program and bindings and starts the clock on `:world` without invoking GNAT. Check `(c.display :utc)` and `(c.get :station :utc)`. If needed, refuel it. To omit the third clock next boot, use `(c.remove :desktop-boot :extra)`. You can still use `(c.start :utc)` later.

## What persists

The app creates private copies of two 1 MiB disks in `~/Library/Application Support/Cadet/Desktop/` on first launch. Guest SQLite stores program Spaces, source, executable objects, namespaces, the boot plan and guest Fennel environments on `spaces.raw`. The guest bookkeeper owns `sponsors.raw`. Quit before backing up both files together. A new boot creates fresh executions and frames. The app uses the framework's fsync synchronization mode. We tested orderly restart, with no claim about sudden power loss.

The optional compiler cache lives under `Desktop/Compiler`. Each desktop profile keeps its own collection. The default guest has a local VirtIO socket and two disks. With `--station` the guest loads four more programs from the boot plan. A collection predating networking can use the read-only copies in the guest collection actor without rewriting its boot plan. Removing a network role from a provisioned plan fails the network boot.

## Where code runs

Apple Virtualization.framework boots Keel as the guest kernel. [AppKit](desktop.inc) paints the guest's drawing commands. Its [prompt selector](prompt.inc) sends guest input directly to the controller. The [guest interpreter](../net/web/repl.c) runs Fennel and Lua in its own address space. It exchanges messages with the [desktop actor](../display/initial/desktop.adb), which forwards environment requests to guest SQLite. The interpreter has no disk mapping. A [controller](live.lua) sends time samples and REPL operations through a [session](session.inc) that survives a change of vsock connection in the [Virtualization.framework helper](machine.m). The guest runs the schedulers, drivers, display, clock, simulation, program loader and SQLite services. Closing the window ends the session. Mac tools, the tour and the hosted compiler run with your Mac account's authority.

[Keel's privileged image](../kernel/initial/README.md) contains three SPARK units and two AArch64 assembly units. [The build](board.sh) checks that link separately before packing any userspace code. The [SPARK vsock driver](board/vsock.adb) runs in the EL0 serial actor. The [SQLite adapters](../display/collection.c) and some user runtime code still use C.

The [NIC](../net/client-nic.c), IPv4, UDP and application actors run at EL0 in separate address spaces. The guest checks the NIC ELF against the bundled build before granting it a device. The NIC and vsock have separate 32 KiB DMA pools. The C NIC remains trusted for its DMA descriptors.

The CPU enforces the actor's page permissions. DMA is different. A device uses guest physical addresses supplied by its driver. [The vsock proof](../VERIFICATION.md#apple-desktop) checks that the serial driver uses only the granted pages and gives the device ranges inside its 32 KiB pool. The board has no guest IOMMU enforcing that limit on replacement code or a misbehaving device.

## When a driver dies

Try this in the live app. Save the execution you want to kill first. The kill deliberately faults the guest driver while it is returning the answer.

```fennel
(global saved (c.vsock))
(global before (c.display))
(c.kill saved)
(c.vsock)
(c.kill saved)
(= before.boot (. (c.display) :boot))
```

Expect `:restarted`, a new driver ID and generation, `:stale`, then `true`. The old record still means the old execution. A later `(c.kill :vsock)` targets the current driver. Prefer the record form if you have also named a drawing actor `:vsock`. The Mac keeps your REPL globals and history. The guest keeps your running programs, budgets and their frames. The new driver inherits the remaining CPU allowance and renewal deadline.

The [desktop supervisor](../display/initial/services.adb) retries one interrupted exchange on a fresh guest port. The Mac retains its last answer so a retry cannot consume your next command or print a duplicate reply. The driver must observe device reset before clearing and reusing the DMA pool. A second fault in the same exchange, a failed recovery or exhausted ports can still stop the desktop. Quit and reopen in that case. A VM or app exit ends the REPL session.

Run `./mac/check.sh` after building for the live test with disposable disks. It also runs the [lower-level experiment](../VERIFICATION.md#driver-retirement-on-apple-vz) that observes a device write after driver death.

## Optional single-frame Studio

Run `/Applications/Cadet.app/Contents/MacOS/Cadet --studio` to open the earlier painter experiment. The first launch renders Dawn. Pick **Dusk** or **Night** to run the painter again. Click **Guide** for a short experiment, or type one line at a time and press Return. Up and Down recall commands.

```fennel
(c.station)
(c.bindings :artist)
(c.show :painter)
(c.draw :artist :night)
```

The buttons submit the same Fennel calls you can type. The artist reads its program through the `:program` binding and draws to the Space named by `:surface`. Try changing that destination.

```fennel
(c.surface :harbor)
(c.bind :artist :surface :harbor)
(c.draw :artist :dawn)
(c.bind :artist :surface :sky)
```

Studio shows the latest frame and labels it with its destination. It saves the journals, bindings, source text and ELF objects under `~/Library/Application Support/Cadet/Studio/Spaces`. Check with `(c.where)`. The frame itself is transient. Reopening shows the saved bindings and waits for you to choose a palette. Studio keeps these files separate from the live desktop.

### Edit the Studio painter

This example changes the color of the dusk sky. The original `:painter` keeps its own source and executable.

```fennel
(c.fork :painter :coral)
(global body (c.text :coral :source))
(c.text :coral :source (string.gsub body "FF805C" "FC4779"))
(c.build :coral)
(c.reads :coral :elf-aarch64)
(c.bind :artist :program :coral)
(c.draw :artist :dusk)
```

The first build fetches the pinned AArch64 GNAT archive (about 128 MB) and runtime specification with [tools.sh](../tools.sh). The compiler cache lives next to the collection in `Compiler`. On failure, read `(c.text :gnat :diagnostics)`. The previous ELF remains available. Quit, reopen and click **Dusk** to draw the saved version without building. Restore the original with `(c.bind :artist :program :painter)`. If you already have a fork called `:coral`, reuse it or pick a fresh name.

Studio builds a trusted Ada `Scene` package with the [painter interface](../display/scene.ads) and a single read-only segment. Build only code you trust. Fennel, Lua and the compiler have your Mac account's authority. Edited programs do not automatically undergo formal verification.

### Where the Studio VM starts and stops

[AppKit](main.m) runs a separate hosted REPL. The [Studio profile](studio.lua) exposes local Space operations and the compiler. On each draw the hosted shell resolves the current bindings and sends one ELF to [paint](vz.m), the Studio helper with Apple's virtualization entitlement. It checks the segment layout, installs the code and palette in the fixed guest template, and boots a one-vCPU ARM guest. No host disk or NIC is attached.

This uses the existing [split-root Keel image](../display/map.ld). The [painter](../display/scene.adb) and [surface service](../display/surface.adb) run at EL0 in separate address spaces. The painter has a single IPC selector. The [board mappings](../display/board.adb) grant the PCI and device windows only to the service. The trusted service owns DMA. It sends 240 opaque rows and a flush over VirtIO vsock port 9004. The host checks the rectangles, acknowledges the complete frame and publishes it after the guest stops. A missing binding blocks a new draw. There is no continuous guest between frames.

## Build and test

From the project root with Apple command line tools installed, run the following. The build machine needs the cross compiler to create the bundled guest.

```sh
./tools.sh
./mac/build.sh
open build/mac/Cadet.app
```

The build writes `Cadet-arm64.zip`, `Cadet-Station-arm64.zip` and their SHA-256 files under `build/mac/`. It signs both apps ad hoc. Use the ZIPs to preserve the bundles if a synchronized folder adds Finder metadata. This local developer build has no Developer ID or notarization.

```sh
./mac/check.sh
./spaces/repl.sh --check
```

The [document test](document-test.fnl) covers a second price change, a stale selection, a replaced function, an exhausted loop, a worker denied owner access and a guest reboot with fresh funding. The first check verifies the ZIP and code signatures, tries to link C into the privileged image and exercises the regular desktop, [guided tour](Tour.fnl) and Studio using disposable disks. It compares the tour with [plain file replacement](compare.sh). It tests an edited clock in a four-CPU desktop, a stale kill after restart, and the same saved clock on six CPUs with the compiler cache removed. It checks the amber lettering in the actual drawing and verifies a 65,536-byte vsock round trip across the reboot. The test uses the build machine's cached compiler downloads.

For the live board run [the Apple checks](../VERIFICATION.md#apple-desktop) with `./mac/prove.sh`. For Studio run `./display/prove.sh`. GNATprove covers the [SPARK display project](../display/display.gpr). It assumes the machine interfaces and does not verify AppKit, hosted policy, Apple virtualization, DMA or arbitrary replacements for the painter.
