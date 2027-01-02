# Getting started with Cadet Spaces

[Install and open Cadet.app](release/README.md). Choose **Guided tour** to follow along with Return on a temporary desktop. Close the tour to discard its edits. Prefer clicking? Try [New quote example](mac/README.md#edit-a-space-in-a-document-window).

**To type the examples below**, select **Mac tools** on the regular desktop. To save functions inside Keel, try [forking the guest prompt](README.md#fork-a-fennel-environment-in-the-guest). Press Return after each line. This desktop saves changes across boots. Choose unused names if you repeat an exercise.

## Read a moving value

Watch the bouncing balls. Enter this line twice using Up and Return.

```fennel
(c.get :outputs :simulation)
```

Look for the frame number and the height of the first ball under `:frame` and `:value`. You just read a document while another program was writing it. Cadet calls that document a **Space**. Here `:outputs` names the Space and `:simulation` names one entry. In Fennel, `:simulation` means the string `"simulation"`. The shortcut `c` means `cadet`.

[Try a quote](#1-change-the-deal) · [Change one boot](#3-fork-the-desktop-itself) · [Edit a clock](#4-make-a-clock-run-backwards) · [Add a sphere](#give-a-fork-its-own-sphere)

## 1. Change the deal

Make a price list for seven hours of work at six per hour. Give a worker a **fork**, a working copy that remembers where it started.

```fennel
(c.new :prices)
(c.put :prices :units 7)
(c.put :prices :rate 6)
(c.put :prices :note :draft)
(c.fork :prices :trial)
```

A **binding** tells the worker what its local name `:work` means. Point it at `:trial`. Save a Fennel function called `calculate` for this session. When you call `c.run`, it passes the bound Space to the function as `s`.

```fennel
(c.bind :worker :work :trial)
(global calculate (fn [s] (s.put :total (* (s.get :units) (s.get :rate)))))
(c.run :worker :work calculate)
(c.put :trial :note :computed)
(c.show :trial)
(c.reads :trial :total)
```

The draft shows **42**. `reads` answers “Which versions of `:units` and `:rate` produced this total?” Only reads through the tracked Space count.

Back in `:prices`, delete the note, compact the edit log into a snapshot and raise the rate. Now try to publish both draft fields.

```fennel
(c.remove :prices :note)
(c.compact :prices)
(c.put :prices :rate 8)
(c.merge :trial [:total :note])
```

Expect `{:note "deleted" :total "stale"}`. The note stays deleted even after compaction. The total is stale because the rate changed. You can still inspect the original draft with `(c.show :trial)`. [Compare the same edit with files](WHY.md#try-the-same-edit-two-ways).

## 2. Keep the answer, leave the draft

In the same session, fork the updated prices. Redirect `:work` and run the same function. Add a private memo and inspect the differences before publishing just the total.

```fennel
(c.fork :prices :quote)
(c.bind :worker :work :quote)
(c.run :worker :work calculate)
(c.put :quote :memo :draft)
(c.diff :quote)
(c.merge :quote [:total])
(c.show :prices)
(c.show :quote)
```

Both Spaces show **56**. Only `:quote` has the memo. Try `(c.history :prices :total)` to see what was published.

## 3. Fork the desktop itself

The startup plan is a Space too. Try one boot without the simulation.

```fennel
(c.fork :desktop-boot :quiet)
(c.remove :quiet :simulation)
(c.boot :quiet)
```

Quit with **Command-Q** and reopen Cadet. The clock runs alone. Check `(c.boot)`. Quit and reopen once more and the balls are back.

## 4. Make a clock run backwards

Leave the clock and simulation running. Fork the clock’s program and look at the Ada source stored under `:source`.

```fennel
(c.fork :timepiece :reverse)
(c.text :reverse :source)
```

Find the line starting with `T := Integer`. Use Fennel’s find-and-replace to subtract the time from 86,399, the last second of the day. Change the description the clock publishes, too.

```fennel
(global body (c.text :reverse :source))
(global edited (string.gsub body "T := Integer" "T := 86_399 - Integer"))
(global final (string.gsub edited "Local seconds since midnight" "Seconds until 23:59:59"))
(c.text :reverse :source final)
```

Here `final` is the edited text. Typing `:final` would save the word “final” as your entire program. The first build downloads GNAT (about 128 MB).

**Ask a Space to compile it.** Your `:compiler` binding points to `:gnat`. That Space holds the request and result. GNAT runs on the Mac. Give `build` just the fork name so it uses your saved edit.

```fennel
(c.resolve :user :compiler)
(c.build :reverse)
(c.show :gnat)
(= (c.get :gnat :result) (c.get :reverse :elf-aarch64))
(c.reads :reverse :elf-aarch64)
```

Expect `true` from the comparison. Both Spaces point to the same executable. Remember how `reads` explained the quote? Now it tells you which source version produced a binary.

Give the new clock its own panel. Fork the original clock’s bindings so both clocks get the same time input, then change just the program and destination.

```fennel
(c.surface :mirror)
(c.fork-actor :clock :backwards)
(c.bind :backwards :program :reverse)
(c.bind :backwards :surface :mirror)
(c.start :backwards)
(c.refuel :backwards :time 50)
```

The last line gives the new actor 50 milliseconds of CPU time from `:time`. Watch one clock tick forward and the other tick back. Both run in Keel. Try `(c.get :outputs :backwards)` to read the countdown, then `(c.kill :backwards)` to stop just your copy.

## Give a fork its own sphere

On the regular Mac desktop, choose **Spaces → Raytrace Orbit…**, enter `relit` and click **This Mac**. This creates `:scene` and a fork with a different light. Rendering requires support for a 10-CPU guest.

Back at the desktop prompt, make your own fork. Create a teal sphere and add a link to it.

```fennel
(c.fork :scene :extra)
(c.sphere :moon 2650 8450 0 1536 :lagoon)
(c.put :extra :object-moon :moon)
(c.diff :extra)
```

Render `extra`. Look for the new sphere reflected in the brass one. Move it with `(c.put :moon :x 5000)` and render again. **Replay** shows the saved image. [Explore shared objects and larger scenes](mac/README.md#raytrace-orbit).

## Where next?

Switch to **Keel guest** and [fork the prompt](README.md#fork-a-fennel-environment-in-the-guest). Edit a helper, reboot and see why publishing its caller alone would change the result. With a source checkout you can also [publish a website](net/web/README.md) from a separate guest.

[Save a calculation in a Space](mac/README.md#save-your-own-calculation) · [Keep your clock after a reboot](mac/README.md#keep-an-edited-clock-across-boots) · [Watch workers paint Mandelbrot](mac/README.md#watch-a-mandelbrot-space) · [Browse experiments](EXPERIMENTS.md)
