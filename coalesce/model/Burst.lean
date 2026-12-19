import Init

/- A finite sequence of successful atomic withdrawals, in publication
   order, during one execution epoch with no intervening drain.
   The sends field counts logical obligations, including when helpers
   can issue redundant physical SGIs. Revisions are natural numbers. The guest refuses to wrap. -/
namespace Keel.Burst

structure View where
  version : Nat
  pending : Bool
  sends : Nat
  waiting : Nat → Prop

def cancel (s : View) (i : Nat) : View :=
  { version := s.version + 1
    pending := true
    sends := if s.pending then s.sends else s.sends + 1
    waiting := fun j => s.waiting j ∧ j ≠ i }

def publish (s : View) : List Nat → View
  | [] => s
  | i :: rest => publish (cancel s i) rest

theorem monotone (s : View) (xs : List Nat) :
    s.version ≤ (publish s xs).version := by
  induction xs generalizing s with
  | nil => exact Nat.le_refl _
  | cons i xs ih => exact Nat.le_trans (Nat.le_succ _) (ih (cancel s i))

theorem retry (s : View) (i : Nat) (xs : List Nat) :
    s.version ≠ (publish s (i :: xs)).version :=
  Nat.ne_of_lt (Nat.lt_of_succ_le (monotone (cancel s i) xs))

theorem noResurrection (s : View) (xs : List Nat) (j : Nat)
    (live : (publish s xs).waiting j) : s.waiting j ∧ j ∉ xs := by
  induction xs generalizing s with
  | nil => exact ⟨live, fun h => nomatch h⟩
  | cons i xs ih =>
    have h := ih (cancel s i) live
    refine ⟨h.1.1, ?_⟩
    intro member
    cases member with
    | head => exact h.1.2 rfl
    | tail _ m => exact h.2 m

theorem alreadyPending (s : View) (xs : List Nat) (h : s.pending = true) :
    (publish s xs).sends = s.sends := by
  induction xs generalizing s with
  | nil => rfl
  | cons i xs ih =>
    exact (ih (cancel s i) rfl).trans (if_pos h)

theorem oneSend (s : View) (i : Nat) (xs : List Nat) (empty : s.pending = false) :
    (publish s (i :: xs)).sends = s.sends + 1 := by
  refine (alreadyPending (cancel s i) xs rfl).trans ?_
  exact if_neg (fun h => Bool.noConfusion (empty.symm.trans h))

#print axioms retry
#print axioms noResurrection
#print axioms oneSend
end Keel.Burst
