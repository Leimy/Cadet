import Init

namespace Keel.Queue

-- One channel projected from the shared word. The holder is a ghost
-- identity for the CPU which won the compare-and-swap. Other channels
-- can request a recheck while the old holder is finishing a failed Run.
structure Lane where
  pending : Bool
  holder : Option Nat

inductive Event where
  | notify
  | take (cpu : Nat)
  | finish (cpu : Nat) (ran : Bool)

def step (s : Lane) : Event → Lane
  | .notify => {s with pending := true}
  | .take c =>
      match s with
      | ⟨true, none⟩ => ⟨false, some c⟩
      | _ => s
  | .finish c ran =>
      if s.holder = some c then ⟨s.pending || ran, none⟩ else s

-- A new wake does not permit a second winner for the same turn.
theorem exclusive (p : Bool) (first second : Nat) :
    step ⟨p, some first⟩ (.take second) = ⟨p, some first⟩ := by
  cases p <;> rfl

-- Record a new, successful take separately from speculative attempts.
def accepted (s : Lane) : Event → Prop
  | .take _ => s.pending = true ∧ s.holder = none
  | _ => False

def noTake : Lane → List Event → Prop
  | _, [] => True
  | s, e :: es => ¬accepted s e ∧ noTake (step s e) es

theorem preserve (s : Lane) (e : Event) (pending : s.pending = true)
    (miss : ¬accepted s e) : (step s e).pending = true := by
  rcases s with ⟨p, h⟩
  change p = true at pending
  subst p
  cases e with
  | notify => rfl
  | take c =>
    cases h with
    | none => exact False.elim (miss ⟨rfl, rfl⟩)
    | some _ => rfl
  | finish c ran =>
    rw [step]
    split <;> rfl

-- After publication, any finite number of failed attempts and late
-- releases leaves the recheck pending until some CPU takes it.
theorem noLostWake (events : List Event) (s : Lane)
    (p : s.pending = true) (h : noTake s events) :
    (events.foldl step s).pending = true := by
  induction events generalizing s with
  | nil => exact p
  | cons e rest ih =>
    rw [noTake] at h
    exact ih (step s e) (preserve s e p h.1) h.2

#print axioms exclusive
#print axioms noLostWake
end Keel.Queue
