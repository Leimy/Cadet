# Getting started with Cadet Spaces

A worker just quoted you **42**. Change the price before you accept the quote. Can the old answer sneak through?

## 1. Change the deal

New checkout? [Get the source and Apple’s build tools](README.md#reproduce-on-apple-silicon). From `keel-spark` on your Mac, run `./policy/host.sh` once to build the shell. The first build downloads Lua and Fennel. The disposable demo runs offline without a VM.

```sh
./spaces/repl.sh --demo
```

At the `>>` prompt, try these in order. `c` is short for `cadet`.

```fennel
(c.show :main)
(c.show :trial)
(c.reads :trial :total)
```

You have two Spaces. `:main` is yours. The worker used a fork called `:trial` to multiply 7 units by 6. `reads` shows which **versions** of those inputs produced 42.

The demo deleted `:note` from the parent and compacted its history while the worker still had a copy. Now raise the rate and try to bring back both edits.

```fennel
(c.put :main :rate 8)
(c.merge :trial [:total :note])
```

Expect `{:note "deleted" :total "stale"}`. The note stays deleted. The worker can still inspect the old quote. Neither side had to wait for the other to finish editing.

## 2. Keep the answer, leave the draft

Fork the updated prices. A **binding** tells the worker which Space its local name `:work` points to. Redirect it to the new fork.

```fennel
(c.fork :main :quote)
(c.bind :worker :work :quote)
```

`run` passes that Space to the function as `s`. The calculation never needs to know the name `:quote`.

```fennel
(c.run :worker :work (fn [s]
  (s.put :total (* (s.get :units) (s.get :rate)))
  (s.put :memo :draft)))
(c.diff :quote)
(c.merge :quote [:total])
(c.show :main)
(c.show :quote)
```

Both now show **56**. Only the fork has the memo. Try `(c.history :main :total)` to see what got published.

## 3. Fork the desktop itself

Press **Ctrl-D** to leave the demo. [Build the live desktop](README.md#build-the-live-desktop) once. The build instructions end by opening this separate saved desktop. Use the same command to return. No remote peer is needed.

```sh
./display/terminal.sh --live --desk practice
```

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

Press **Ctrl-D** at an empty prompt and repeat the same shell command. The clock runs alone. Check `(c.boot)`. Reopen once more and the balls are back. [Keep the change or try a broken plan](display/README.md#try-a-desktop-for-one-boot).

## 4. Make a clock run backwards

Stay in the practice desktop. Leave the clock and simulation running. Fork the clock’s program and look at the Ada source stored under `:source`.

```fennel
(c.fork :timepiece :reverse)
(c.text :reverse :source)
```

Find the line starting with `T := Integer`. Use Fennel’s find-and-replace to subtract the time from 86,399, the last second of the day. Change the description the clock publishes, too.

```fennel
(let [body (c.text :reverse :source)
      edited (string.gsub body "T := Integer" "T := 86_399 - Integer")
      final (string.gsub edited "Local seconds since midnight" "Seconds until 23:59:59")]
  (c.text :reverse :source final))
```

Here `final` is the edited text. Typing `:final` would save the word “final” as your entire program.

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

- [Make the total recalculate when the rate changes](spaces/SPACES.md#make-the-total-follow-the-rate)
- [Build a UTC clock alongside the original](display/README.md#load-a-utc-clock-without-rebooting)
- [Edit offline and reconcile two desktops](display/README.md#work-offline-with-a-station-space)
