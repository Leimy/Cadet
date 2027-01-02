import Init

namespace Keel.Tree

-- Each live revision, reader or draft holds a flattened page map.
abbrev View := Nat → Nat
structure Entry where
  generation : Nat
  view : View
  scratch : Option Nat
abbrev Directory := Nat → Option Entry

def Spare (d : Directory) (f : Nat) : Prop :=
  ∀ i e, d i = some e → e.scratch ≠ some f ∧ ∀ k, e.view k ≠ f

def replace (v : View) (key frame : Nat) : View :=
  fun j => if j = key then frame else v j

def drop (d : Directory) (i g : Nat) : Directory :=
  fun j => if j = i then
    match d i with
    | some e => if e.generation = g then none else some e
    | none => none
  else d j

theorem staleDrop {d : Directory} {i g : Nat} {e : Entry}
    (live : d i = some e) (old : e.generation ≠ g) (j : Nat) :
    drop d i g j = d j := by
  unfold drop
  by_cases eq : j = i
  · subst j
    rw [if_pos rfl, live]
    exact if_neg old
  · exact if_neg eq

theorem lastReference {d : Directory} {i f : Nat} {e : Entry}
    (live : d i = some e)
    (sole : ∀ j a, j ≠ i → d j = some a →
      a.scratch ≠ some f ∧ ∀ k, a.view k ≠ f) :
    Spare (drop d i e.generation) f := by
  intro j a hit
  unfold drop at hit
  by_cases eq : j = i
  · rw [if_pos eq, live] at hit
    change (if e.generation = e.generation then none else some e) = some a at hit
    rw [if_pos rfl] at hit
    contradiction
  · rw [if_neg eq] at hit
    exact sole j a eq hit

theorem inherited {d : Directory} {i key frame : Nat} {child : Entry}
    (live : d i = some child) (fork : child.view = replace v key frame)
    (j : Nat) (other : j ≠ key) : ¬ Spare d (v j) := by
  intro free
  apply (free i child live).2 j
  rw [fork]
  exact if_neg other

theorem shadow {v : View} {key frame old : Nat} (fresh : frame ≠ old)
    (unique : ∀ j, j ≠ key → v j ≠ old) :
    ∀ j, replace v key frame j ≠ old := by
  intro j
  unfold replace
  by_cases eq : j = key
  · rw [if_pos eq]
    exact fresh
  · rw [if_neg eq]
    exact unique j eq

variable {Page : Type}
abbrev Memory (P : Type) := Nat → P
def write (m : Memory Page) (frame : Nat) (value : Page) : Memory Page :=
  fun f => if f = frame then value else m f

-- Follow any still-visible view, even when the slot that pins it changes.
-- A store (including a scrub) requires a reservation made while spare.
-- No writer survives publication. Retirement is an assumption of this model.
inductive History (v : View) (initial : Memory Page) : Memory Page → Prop
  | start : History v initial initial
  | edit {m : Memory Page} (before : History v initial m)
      (d : Directory) (i : Nat) (e : Entry) (held : d i = some e)
      (visible : e.view = v) (f : Nat) (free : Spare d f) (p : Page) :
      History v initial (write m f p)

theorem immutable {v : View} {initial m : Memory Page} (h : History v initial m) :
    ∀ k, m (v k) = initial (v k) := by
  induction h with
  | start => exact fun _ => rfl
  | edit _ _ i e held visible f free _ ih =>
    intro k
    have ne := (free i e held).2 k
    rw [visible] at ne
    exact Eq.trans (if_neg ne) (ih k)

#print axioms staleDrop
#print axioms lastReference
#print axioms inherited
#print axioms shadow
#print axioms immutable
-- A view may now name a frame per *word*.  The physical page is still
-- the unit of reservation.  Every selected frame has to remain pinned.
namespace Merge
def choose (b l r : Nat) : Option Bool :=
  if l = r then some false else if r = b then some false
  else if l = b then some true else none

theorem conflict (b l r : Nat) :
    choose b l r = none ↔ l ≠ r ∧ l ≠ b ∧ r ≠ b := by
  unfold choose
  constructor
  · intro h
    by_cases lr : l = r
    · rw [if_pos lr] at h
      contradiction
    rw [if_neg lr] at h
    by_cases rb : r = b
    · rw [if_pos rb] at h
      contradiction
    rw [if_neg rb] at h
    exact ⟨lr, fun lb => by rw [if_pos lb] at h; contradiction, rb⟩
  · intro h
    rw [if_neg h.1, if_neg h.2.2, if_neg h.2.1]

-- Both sides' changes must survive every successful decision, including
-- identical concurrent changes. The decision selects one physical source.
def pick (bit : Bool) (l r : Nat) := if bit then r else l

theorem agree {b l r : Nat} {bit : Bool} (ok : choose b l r = some bit) :
    (l ≠ b → pick bit l r = l) ∧ (r ≠ b → pick bit l r = r) := by
  unfold choose at ok
  by_cases lr : l = r
  · rw [if_pos lr] at ok
    cases ok
    exact ⟨fun _ => rfl, fun _ => lr⟩
  rw [if_neg lr] at ok
  by_cases rb : r = b
  · rw [if_pos rb] at ok
    cases ok
    exact ⟨fun _ => rfl, fun h => False.elim (h rb)⟩
  rw [if_neg rb] at ok
  by_cases lb : l = b
  · rw [if_pos lb] at ok
    cases ok
    exact ⟨fun h => False.elim (h lb), fun _ => rfl⟩
  rw [if_neg lb] at ok
  contradiction

def join (l r : View) (bits : Nat → Bool) : View :=
  fun j => pick (bits j) (l j) (r j)

theorem zeroCopy (l r : View) (bits : Nat → Bool) (j : Nat) :
    join l r bits j = l j ∨ join l r bits j = r j := by
  unfold join
  cases bits j
  · exact Or.inl rfl
  · exact Or.inr rfl

-- Replacing the right-hand key in a copy of the left directory preserves
-- both edits and every other physical frame, even over a nonempty parent.
theorem disjoint (v : View) (x y f g : Nat) (ne : x ≠ y) :
    let m := replace (replace v x f) y g
    m x = f ∧ m y = g ∧ ∀ j, j ≠ x → j ≠ y → m j = v j := by
  intro m
  constructor
  · unfold m replace
    rw [if_neg ne, if_pos rfl]
  constructor
  · exact if_pos rfl
  · intro j jx jy
    unfold m replace
    rw [if_neg jy, if_neg jx]

-- Reading through a bit selects the agreed value from the actual frame.
theorem mixedRead (mem : Memory (Nat → Nat)) (v l r : View)
    (bits : Nat → Bool) (j : Nat)
    (ok : choose (mem (v j) j) (mem (l j) j) (mem (r j) j) = some (bits j)) :
    (mem (l j) j ≠ mem (v j) j → mem (join l r bits j) j = mem (l j) j) ∧
    (mem (r j) j ≠ mem (v j) j → mem (join l r bits j) j = mem (r j) j) := by
  have a := agree ok
  have sel : mem (join l r bits j) j = pick (bits j) (mem (l j) j) (mem (r j) j) := by
    unfold join
    cases bits j <;> rfl
  rw [sel]
  exact a

-- Building an arbitrary sequence of manifests allocates no payload and
-- therefore leaves *all* earlier words intact, even on unselected frames.
-- Between publications, other actions may write only to spare frames.
inductive Steps (v : View) (initial : Memory Page) : Memory Page → Prop
  | start : Steps v initial initial
  | publish {m} (prev : Steps v initial m) (l r : View) (bits : Nat → Bool)
      (published : View) (selected : published = join l r bits) : Steps v initial m
  | edit {m} (prev : Steps v initial m) (d : Directory) (i : Nat) (e : Entry)
      (held : d i = some e) (visible : e.view = v) (f : Nat)
      (free : Spare d f) (p : Page) : Steps v initial (write m f p)

theorem originals {v : View} {initial m : Memory Page} (steps : Steps v initial m) :
    ∀ j, m (v j) = initial (v j) := by
  apply immutable
  induction steps with
  | start => exact .start
  | publish _ _ _ _ _ _ ih => exact ih
  | edit _ d i e h vis f free p ih => exact .edit ih d i e h vis f free p

theorem retained {l r : View} {bits : Nat → Bool} {d : Directory}
    {i : Nat} {e : Entry} (held : d i = some e) (visible : e.view = join l r bits)
    (j : Nat) : ¬ Spare d (pick (bits j) (l j) (r j)) := by
  intro free
  apply (free i e held).2 j
  rw [visible]
  rfl

#print axioms conflict
#print axioms agree
#print axioms zeroCopy
#print axioms disjoint
#print axioms mixedRead
#print axioms originals
#print axioms retained
end Merge
namespace Compact

-- The issuer prepares an entire page from the old selectors, then changes
-- the one directory. Existing reader mappings keep their old selectors.
abbrev PageData := Nat → Nat
abbrev Pool := Memory PageData
def read (m : Pool) (v : View) : PageData := fun j => m (v j) j
def copy (m : Pool) (v : View) (f : Nat) := write m f (read m v)
def packed (f : Nat) : View := fun _ => f

theorem equivalent (m : Pool) (v : View) (f j : Nat) :
    read (copy m v f) (packed f) j = read m v j := by
  unfold read copy packed write
  rw [if_pos rfl]
  rfl

theorem priorLease {d : Directory} {i : Nat} {e : Entry} {f : Nat}
    (held : d i = some e) (free : Spare d f) (m : Pool) (v : View) (j : Nat) :
    read (copy m v f) e.view j = read m e.view j := by
  have ne := (free i e held).2 j
  unfold read copy write
  rw [if_neg ne]

theorem distinctReservations {m : Pool} {v w : View} {f g : Nat} (avoid : g ≠ f)
    (j : Nat) : read (copy (copy m v f) w g) (packed f) j = read m v j := by
  have ne : f ≠ g := fun eq => avoid eq.symm
  have same : copy (copy m v f) w g f = copy m v f f := if_neg ne
  exact Eq.trans (congrArg (fun p => p j) same) (equivalent m v f j)

-- An arbitrary finite sequence of representation changes preserves the
-- logical content. A new user edit starts a new logical revision.
inductive Repacked (initial : PageData) : Pool → View → Prop
  | start (m : Pool) (v : View) (h : ∀ j, read m v j = initial j) : Repacked initial m v
  | step {m v} (h : Repacked initial m v) (f : Nat) :
      Repacked initial (copy m v f) (packed f)

theorem allDepths {initial : PageData} {m : Pool} {v : View}
    (h : Repacked initial m v) : ∀ j, read m v j = initial j := by
  induction h with
  | start _ _ eq => exact eq
  | step _ f ih => exact fun j => Eq.trans (equivalent _ _ f j) (ih j)

#print axioms equivalent
#print axioms priorLease
#print axioms distinctReservations
#print axioms allDepths
end Compact
end Keel.Tree
