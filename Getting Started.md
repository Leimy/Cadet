# Getting started with Cadet Spaces

A worker just quoted you **42**. Change the price before you accept the quote. Can the old answer sneak through?

## 1. Change the deal

From `keel-spark` on your Mac, run `./policy/host.sh` once to build the shell. Then start a disposable demo. No VM or network needed.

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

Press **Ctrl-D** to leave the demo. With [Drawterm set up](display/README.md#build-and-check), open a separate saved desktop. No remote peer is needed.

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

## Pick your next experiment

- [Make the total recalculate when the rate changes](spaces/SPACES.md#make-the-total-follow-the-rate)
- [Build a UTC clock alongside the original](display/README.md#load-a-utc-clock-without-rebooting)
- [Edit offline and reconcile two desktops](display/README.md#work-offline-with-a-station-space)
