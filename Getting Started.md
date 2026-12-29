# Getting started with Cadet Spaces

[Install the Mac app](release/README.md). Open it, click **Guided tour** and press Return. The tour tells you what each step will do, then runs that Fennel code. It has its own temporary desktop. Close the tour to discard its experiments. No compiler or network connection is needed.

### Start with something you can see

Watch the balls. In the regular desktop type this line twice, pressing Return each time.

```fennel
(c.get :outputs :simulation)
```

Look for `:frame` and `:value`. The simulation publishes its first ball's height. Think of `:outputs` as a document you can open while someone is writing in it. Cadet calls it a **Space**. The name `:simulation` picks one entry. The colon tells Fennel to use the name literally. `c` is short for `cadet`.

Click **Spaces → timepiece → Open**. This time the document describes the clock program. **Info** lets you inspect it. **Fork…** prepares a command to make a working copy. You can change the suggested name before pressing Return.

### Move one light

Choose **Spaces → Raytrace Orbit…**, enter `relit` and click **This Mac**. The left picture uses `:scene`. The right uses `:relit`, a saved fork with the light moved. Try these in the **original** desktop.

```fennel
(c.show :scene)
(c.diff :relit)
(c.put :relit :light 6)
(c.get :scene :light)
```

The last line still returns 2. Render `relit` again and watch the highlights and shadows change on the right. **Replay** just shows saved tiles. [Try your own fork](mac/README.md#raytrace-orbit).

### Give a fork its own sphere

With the [source build](README.md#build-the-mac-app) after Preview 5, try this on the same desktop. Make a fork, create a sphere, then tell the fork where to find it.

```fennel
(c.fork :scene :extra)
(c.sphere :moon 2650 8450 0 1536 :lagoon)
(c.put :extra :object-moon :moon)
(c.diff :extra)
```

Choose **Raytrace Orbit…**, enter `extra` and click **This Mac**. Look for the little teal sphere reflected in the brass one. Now try `(c.put :moon :x 5000)` and render `extra` again. The scene still points at the same object. [Fork an object too](mac/README.md#raytrace-orbit) if you want to change just one copy.

### Try a much larger scene

In the same source build, enter `orrery` in **Raytrace Orbit…**. The first run saves 217 separate sphere Spaces and forks the center sphere. The right panel has a silver center. You can turn it teal without touching the original.

```fennel
(c.get :orrery :object-001)
(c.put (c.get :orrery :object-001) :material :lagoon)
```

Render `orrery` again. The old image keeps its silver center when you replay it. The [desktop guide](mac/README.md#raytrace-orbit) explains which objects the scenes share.

### Prefer a document window?

Choose **Spaces → New quote example** to open a [document window](mac/README.md#edit-a-space-in-a-document-window). Select **total** to see what changed. Click **Recompute in new fork…**. Review the saved Fennel, leave `billing` and 5,000 instructions in place, then click **Run once**. Check the total and click **Publish selected**. Open the parent to verify your result. Try [saving your own function](mac/README.md#save-your-own-calculation) to see how changing the code makes a result stale.

### Prefer to type the tour yourself?

Use the regular desktop for the following examples. Its changes persist across boots. Choose fresh Space and actor names if you have tried them before.

## 1. Change the deal

A worker calculates seven times six. You'll change the price before accepting the answer. At the `>>` prompt enter one line at a time.

Start with a price list. A **fork** is a working copy that remembers its starting point. A **binding** tells the worker which Space its local name `:work` means. Here the hosted Fennel function gets that copy as its argument `s`.

```fennel
(c.new :prices)
(c.put :prices :units 7)
(c.put :prices :rate 6)
(c.put :prices :note :draft)
(c.fork :prices :trial)
(c.bind :worker :work :trial)
(c.run :worker :work (fn [s] (s.put :total (* (s.get :units) (s.get :rate))) (s.put :note :computed)))
```

Compare both Spaces and inspect the inputs to the calculation.

```fennel
(c.show :prices)
(c.show :trial)
(c.reads :trial :total)
```

You have two Spaces. `:prices` is yours. The worker used a fork called `:trial` to multiply 7 units by 6. `reads` shows which **versions** of those inputs produced 42.

Delete the note and compact the parent while the worker still has a copy. Raise the rate and try to bring back both edits.

```fennel
(c.remove :prices :note)
(c.compact :prices)
(c.put :prices :rate 8)
(c.merge :trial [:total :note])
```

Expect `{:note "deleted" :total "stale"}`. The note stays deleted. The worker can still inspect the old quote. Neither side had to wait for the other to finish editing. [How would plain files handle this?](WHY.md#try-the-same-edit-two-ways)

## 2. Keep the answer, leave the draft

Fork the updated prices. A **binding** tells the worker which Space its local name `:work` points to. Redirect it to the new fork.

```fennel
(c.fork :prices :quote)
(c.bind :worker :work :quote)
```

`run` passes that Space to the function as `s`. The calculation never needs to know the name `:quote`.

```fennel
(c.run :worker :work (fn [s] (s.put :total (* (s.get :units) (s.get :rate))) (s.put :memo :draft)))
(c.diff :quote)
(c.merge :quote [:total])
(c.show :prices)
(c.show :quote)
```

Both now show **56**. Only the fork has the memo. Try `(c.history :prices :total)` to see what got published.

## 3. Fork the desktop itself

Watch the bouncing balls, then read the height of the first one. Repeat the second line while it moves.

```fennel
(c.get :station :simulation)
(c.get :outputs :simulation)
```

The simulation publishes into a Space. The plan that starts it is a Space too. Try one boot without it.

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

## Pick your next experiment

- [Watch a Mandelbrot Space fill in](mac/README.md#watch-a-mandelbrot-space) with **Spaces → Paint Mandelbrot… → This Mac** for eight workers. For 40 workers, choose **Both Macs** after pairing with the instructions for [Preview 5](release/README.md#try-the-parallel-renderer) or the [current source build](linda/README.md#pair-a-worker-station). Click **Show workers** to see who painted each tile. Drag a rectangle on the picture to compute that region in a new Space. **Replay** reads the existing tiles without starting workers. **Worker timeline** shows when the calculations overlapped.
- [Give two packers a shared pile of work with Linda](linda/README.md) (source checkout)
- [Make the total recalculate when the rate changes](spaces/SPACES.md#make-the-total-follow-the-rate)
- [Build a UTC clock alongside the original](mac/README.md#keep-an-edited-clock-across-boots)
- [Send UDP from the Mac app to a second Keel guest](mac/README.md#talk-to-a-station)
- [Optional networked board · edit offline and reconcile two desktops](display/README.md#work-offline-with-a-station-space)
