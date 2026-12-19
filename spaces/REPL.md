# Working with Cadet in Fennel

From `cadet/keel-spark`, run `./spaces/repl.sh --demo` for a fresh experiment or `./spaces/repl.sh` for a persistent session. The launcher uses the host C compiler, Lua 5.4.8 and Fennel 1.5.3 from the [policy build](../policy/README.md#reproduce). Run `./policy/build.sh` first if that cache is missing. The launcher works offline with the existing cache.

At the prompt, `(cadet.help)` lists Space operations. Type `,help` for the Fennel REPL commands and Ctrl-D to leave. The demo writes into a new directory under `build/spaces/`. The normal session saves named Spaces in `.cadet/` and reopens them on the next launch. Only one session can write that directory at a time. You can also run `./spaces/repl.sh path/to/program.fnl` with a path relative to Keel or an absolute path.

## Try the prepared example

The [demo](demo.fnl) has already run the computation. The parent removed its note and compacted while the trial still held the old version. Try these forms at the prompt.

```fennel
(cadet.diff :trial)
(cadet.merge :trial [:total :note])
(cadet.show :main)
(cadet.show :trial)
(cadet.run :worker :work (fn [s] (+ 1 (s.get :double))))
```

The parent gets 42. Its note stays deleted. The unselected value 84 remains in the trial, so the final expression returns 85. Select the second result later with `(cadet.merge :trial [:double])`.

## Start from an empty main Space

```fennel
(cadet.put :main :units 7)
(cadet.put :main :rate 6)
(cadet.fork :main :estimate)
(cadet.bind :worker :work :estimate)
(cadet.bind :reader :work :main)

(fn compute [s]
  (local total (* (s.get :units) (s.get :rate)))
  (s.put :total total)
  (s.put :double (* 2 total))
  total)

(cadet.run :worker :work compute)
(cadet.run :reader :work (fn [s] (s.get :total)))  ; nil
(cadet.compact :main)
(cadet.diff :estimate)
(cadet.merge :estimate [:total])
(cadet.run :reader :work (fn [s] (s.get :total)))  ; 42
```

An actor's slot resolves to the Space bound when its job begins. Rebind it with another `cadet.bind`. Inspect the namespace with `(cadet.bindings :worker)`. A job receives `s.name`, `s.get`, `s.put`, `s.remove` and `s.show`. The actor runs a Lua coroutine in the trusted host REPL. The bindings select data for a computation. Fennel still has access to the host Lua libraries and the administrative `cadet` API. Only run trusted code. This interface operates on hosted Spaces, independently of the native guest and its CPU budgets.

Use `(cadet.spaces)` to list the names and `(cadet.info :estimate)` to inspect a fork's parent, base generation and original cursor. Actor bindings are session-local. After restarting, bind the saved Space again. Space names start with a lowercase letter and accept lowercase letters, digits and hyphens. Values currently support integers or single tokens containing letters, digits, underscores and hyphens. Compact after eight writes to open the next generation.

## Why the parent can compact

The [host](desk.lua) captures an independent copy of the live rows at the fork point. It publishes the child's own journal and an immutable `origin` file together. The origin holds the parent name, original cursor, versions and values. Neither journal needs old segments from the other. Forks can themselves be compacted, forked and rebound. A merge targets only the immediate parent.

`cadet.diff` compares each proposed record with the saved base and the current parent. `cadet.merge` repeats that comparison and acts only on the selected keys. The commit checks the target version. Each selected change commits separately.

| Status | Meaning |
|---|---|
| `ready` | The parent still has the exact base version, or a new name remains available. |
| `stored N` | The parent committed this change at cursor N. |
| `already` | This result is present, or a requested deletion already holds. |
| `deleted` | The parent deleted the target. The fork still holds its proposal. |
| `changed` | The parent changed or replaced the target, even if it restored the same value. |
| `occupied` | The fork and parent independently created the same name. |
| `unchanged` | The selected key has no fork change. |

Named Spaces keep the last deletion cursor of each absent name through compaction. This also covers a name absent at the fork point that appeared and disappeared in the parent later. The old data payload is absent from the parent's compacted journal. A fork can still retain its independent copy. The origin remains fixed after merge. For a new round of work against a refreshed parent, fork it again under a fresh name.

The comparison covers output records only. If computation inputs also matter, inspect their parent values before publishing or recompute from a fresh fork. This prototype lacks automatic dependency tracking, multi-record transactions and garbage collection of old forks and deletion markers.

## Checks

Run `./spaces/repl.sh --check`. The [first session](forks.fnl) runs two actors against different bindings, computes outputs, changes and compacts the parent, selectively merges, then forks the child. A [new process](resume.fnl) checks the ancestry and conflicts, retries the same merge without advancing the parent cursor and publishes a previously unselected result. A final [REPL session](repl-test.fnl) evaluates a function against the saved fork.
