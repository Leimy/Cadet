import Init

namespace Cadet.Web

-- One accepted connection, after sequence validation and before retirement.
-- None denotes a partial request. A reply is cached until this slot closes.
variable {Reply : Type}
inductive History : Option Reply → Nat → Prop
  | start : History (none : Option Reply) 0
  | part {n} (h : History (none : Option Reply) n) : History (none : Option Reply) n
  | dispatch {n} (h : History (none : Option Reply) n) (r : Reply) : History (some r) (n+1)
  | retry {n} {r : Reply} (h : History (some r) n) : History (some r) n

theorem single {r : Option Reply} {n : Nat} (h : History r n) :
    n = match r with | none => 0 | some _ => 1 := by
  induction h with
  | start => rfl
  | part _ ih => exact ih
  | dispatch _ _ ih => exact congrArg Nat.succ ih
  | retry _ ih => exact ih

def setReply (s : Nat → Option Reply) (i : Nat) (r : Reply) (j : Nat) :=
  if j = i then some r else s j

theorem independent (s : Nat → Option Reply) (i j : Nat) (r : Reply) (other : j ≠ i) :
    setReply s i r j = s j := if_neg other

def cap (a b : Nat) := if a ≤ b then a else b

theorem lower (a b : Nat) : cap a b ≤ a ∧ cap a b ≤ b := by
  unfold cap
  by_cases h : a ≤ b
  · rw [if_pos h]
    exact ⟨Nat.le_refl _, h⟩
  · rw [if_neg h]
    exact ⟨Nat.le_of_lt (Nat.lt_of_not_ge h), Nat.le_refl _⟩

def payload (window mss remaining : Nat) := cap window (cap mss remaining)
theorem bounds (window mss remaining : Nat) :
    payload window mss remaining ≤ window ∧ payload window mss remaining ≤ mss ∧
    payload window mss remaining ≤ remaining := by
  have a := lower window (cap mss remaining)
  have b := lower mss remaining
  exact ⟨a.1, Nat.le_trans a.2 b.1, Nat.le_trans a.2 b.2⟩

-- A reader holds one cell from its first accepted byte to dispatch.
-- Every publication may reuse any other cell, including the current head.
def publish (pages : Nat → Reply) (target : Nat) (body : Reply) (i : Nat) :=
  if i = target then body else pages i

inductive WhilePinned (held : Nat) (before : Nat → Reply) : (Nat → Reply) → Prop
  | start : WhilePinned held before before
  | step {pages} (h : WhilePinned held before pages) (target : Nat) (body : Reply)
      (free : held ≠ target) : WhilePinned held before (publish pages target body)

theorem stable {held : Nat} {before after : Nat → Reply}
    (h : WhilePinned held before after) : after held = before held := by
  induction h with
  | start => rfl
  | step _ _ _ free ih => exact Eq.trans (if_neg free) ih

-- The journal selector is the commit point. Both records travel
-- together. Recovery projects only the parent of the selected record.
structure Record (α : Type) where
  parent : α
  draft : Option α

structure Disk (α : Type) where
  selector : Bool
  cells : Bool → Record α

def recover (disk : Disk Reply) := (disk.cells disk.selector).parent
def stage (disk : Disk Reply) (r : Record Reply) : Disk Reply :=
  {disk with cells := fun i => if i = disk.selector then disk.cells i else r}
def commit (disk : Disk Reply) : Disk Reply :=
  {disk with selector := !disk.selector}

theorem beforeCommit (disk : Disk Reply) (r : Record Reply) :
    recover (stage disk r) = recover disk := by
  cases disk with
  | mk selector cells => cases selector <;> rfl

theorem afterCommit (disk : Disk Reply) (r : Record Reply) :
    recover (commit (stage disk r)) = r.parent := by
  cases disk with
  | mk selector cells => cases selector <;> rfl

-- At the end of a terminal turn HTTP observes the selected parent.
-- A prompt receipt can be absent when the interpreter runs out of time.
def endTurn (disk : Disk Reply) (sent completed : Nat) (prompt : String) :=
  (recover disk, if completed = sent then some prompt else none)

theorem exhaustedAfterCommit (disk : Disk Reply) (r : Record Reply)
    {sent completed : Nat} (old : String) (late : completed ≠ sent) :
    endTurn (commit (stage disk r)) sent completed old = (r.parent, none) := by
  unfold endTurn
  rw [afterCommit, if_neg late]

-- The REPL records the choice with the contents. A missing fork always
-- selects the parent. Treat definitions as key-to-source functions.
structure Environment (α : Type) where
  selected : Bool
  definitions : Record α

def loadEnv (r : Environment Reply) :=
  if r.selected then r.definitions.draft.getD r.definitions.parent
  else r.definitions.parent

def restore (disk : Disk (Environment Reply)) := loadEnv (recover disk)

theorem switchDurable (disk : Disk (Environment Reply)) (p f : Reply) :
    let r : Record (Environment Reply) := ⟨⟨true, ⟨p, some f⟩⟩, none⟩
    restore (stage disk r) = restore disk ∧
    restore (commit (stage disk r)) = f := by
  dsimp only [restore]
  rw [beforeCommit, afterCommit]
  exact ⟨rfl, rfl⟩

def selectKeys (parent child : Nat → Reply) (keys : Nat → Bool) (k : Nat) :=
  if keys k then child k else parent k

theorem keepUnselected (parent child : Nat → Reply) (keys : Nat → Bool)
    (k : Nat) (h : keys k = false) : selectKeys parent child keys k = parent k := by
  unfold selectKeys
  rw [h]
  rfl

-- An edge means a lexically resolved reference in the draft. Assume
-- complete edges from the compiler and a finished worklist. The check
-- only needs source equality for visited helpers outside the selection.
inductive Reachable (keys : Nat → Bool) (edge : Nat → Nat → Prop) : Nat → Prop
  | root {k} (selected : keys k = true) : Reachable keys edge k
  | step {k dep} (path : Reachable keys edge k) (reads : edge k dep) :
      Reachable keys edge dep

theorem mergeDependencies (parent child : Nat → Reply) (keys : Nat → Bool)
    (edge : Nat → Nat → Prop) (visited : Nat → Prop)
    (seed : ∀ k, keys k = true → visited k)
    (closed : ∀ k dep, visited k → edge k dep → visited dep)
    (checked : ∀ k, visited k → keys k = false → parent k = child k)
    (k : Nat) (path : Reachable keys edge k) :
    selectKeys parent child keys k = child k := by
  have seen : visited k := by
    induction path with
    | root selected => exact seed _ selected
    | step _ reads ih => exact closed _ _ ih reads
  cases h : keys k with
  | false => exact (keepUnselected parent child keys k h).trans (checked k seen h)
  | true => exact if_pos h

-- A turn can span multiple interpreter dispatches, e.g. to await storage.
-- Assume each reported charge is bounded by the requested slice.
inductive Turn (limit : Nat) : Nat → Nat → Prop
  | start : Turn limit 0 limit
  | slice {spent left cost} (prior : Turn limit spent left) (within : cost ≤ left) :
      Turn limit (spent + cost) (left - cost)

theorem promptBudget {limit spent left : Nat} (turn : Turn limit spent left) :
    spent + left = limit := by
  induction turn with
  | start => exact Nat.zero_add _
  | slice _ within ih =>
    rw [Nat.add_assoc, Nat.add_sub_of_le within]
    exact ih

#print axioms promptBudget
#print axioms mergeDependencies
#print axioms keepUnselected
#print axioms switchDurable
#print axioms exhaustedAfterCommit
#print axioms beforeCommit
#print axioms afterCommit
#print axioms stable
#print axioms single
#print axioms independent
#print axioms bounds
end Cadet.Web
