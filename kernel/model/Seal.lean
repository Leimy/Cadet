import Init

namespace Keel.Seal

-- One pinned block. An effect covers writable translations, refills and
-- unfinished stores. Retirement/completion removes the old owner's effects
-- on every CPU. As in Buffer.lean, this is the hardware assumption.
variable {CPU Actor Page : Type}
abbrev Rights (C A : Type) := C → A → Prop
abbrev Image (P : Type) := Nat → P
abbrev Overlay (P : Type) := Nat → Option P

def read (base : Image Page) (branch : Overlay Page) (k : Nat) : Page :=
  (branch k).getD (base k)

def put (base : Image Page) (branch : Overlay Page) (key : Nat)
    (edit : Page → Page) : Overlay Page :=
  fun k => if k = key then some (edit (read base branch k)) else branch k

-- Histories start at publication. Even an attempted store from stale
-- authority must be considered. This case is unreachable by induction.
inductive Published (sealed : Image Page) :
    Image Page → Rights CPU Actor → Overlay Page → Prop where
  | publish (owner : Actor) (old : Rights CPU Actor)
      (exclusive : ∀ c a, old c a → a = owner) :
      Published sealed sealed (fun c a => old c a ∧ a ≠ owner) (fun _ => none)
  | share {base w draft} (before : Published sealed base w draft) (_reader : Actor) :
      Published sealed base w draft
  | fork {base w draft} (before : Published sealed base w draft) :
      Published sealed base w (fun _ => none)
  | edit {base w draft} (before : Published sealed base w draft) (k : Nat)
      (f : Page → Page) : Published sealed base w (put base draft k f)
  | store {base w draft} (before : Published sealed base w draft)
      (c : CPU) (a : Actor) (allowed : w c a) (newBase : Image Page) :
      Published sealed newBase w draft

theorem immutable {sealed base : Image Page} {w : Rights CPU Actor} {draft}
    (history : Published sealed base w draft) :
    (∀ k, base k = sealed k) ∧ (∀ c a, ¬ w c a) := by
  induction history with
  | publish _ _ exclusive =>
    exact ⟨fun _ => rfl, fun c a hit => hit.2 (exclusive c a hit.1)⟩
  | share _ _ ih => exact ih
  | fork _ ih => exact ih
  | edit _ _ _ ih => exact ih
  | store _ c a allowed _ ih => exact False.elim (ih.2 c a allowed)

theorem onePage (base : Image Page) (d : Overlay Page) (k : Nat) (f : Page → Page) :
    read base (put base d k f) k = f (read base d k) ∧
    ∀ j, j ≠ k → put base d k f j = d j := by
  constructor
  · unfold read put
    rw [if_pos rfl]
    rfl
  · intro j ne
    exact if_neg ne

-- A first edit obtains its source from the sealed base. Further edits
-- use the private page even when changing a different word in that page.
theorem privateEdits (base : Image Page) (k : Nat) (f g : Page → Page) :
    let d := put base (fun _ => none) k f
    read base (put base d k g) k = g (f (base k)) := by
  intro d
  rw [(onePage base d k g).1]
  exact congrArg g (onePage base (fun _ => none) k f).1

#print axioms immutable
#print axioms onePage
#print axioms privateEdits
end Keel.Seal
