import Init
namespace Shipments

-- One immutable finished ticket. Equality stands for checking the complete
-- request, including the finished revision, worker and packed contents.
-- A successful insert both dispatches and installs its tracking number.
structure Step where
  manifest : Option Nat
  reply : Option Nat
  dispatches : Nat

def send (expected request next : Nat) (saved : Option Nat) : Step :=
  if expected = request then
    match saved with
    | none => ⟨some next, some next, 1⟩
    | some n => ⟨saved, some n, 0⟩
  else ⟨saved, none, 0⟩

theorem recoverReceipt (order tracking later : Nat) :
    let first := send order order tracking none
    let retry := send order order later first.manifest
    first.dispatches = 1 ∧ retry.dispatches = 0 ∧ retry.reply = first.reply := by
  dsimp only [send]
  rw [if_pos rfl, if_pos rfl]
  exact ⟨rfl, rfl, rfl⟩

theorem rejectChange (order other next : Nat) (saved : Option Nat)
    (diff : order ≠ other) :
    send order other next saved = ⟨saved, none, 0⟩ := by
  unfold send
  rw [if_neg diff]

-- Clients may change and replies may be lost. The durable row survives.
def count (order : Nat) (saved : Option Nat) : List (Nat × Nat) → Nat
  | [] => 0
  | (request, next) :: rest =>
    let s := send order request next saved
    s.dispatches + count order s.manifest rest

theorem noMoreDispatches (order tracking : Nat) (requests : List (Nat × Nat)) :
    count order (some tracking) requests = 0 := by
  induction requests with
  | nil => rfl
  | cons head tail ih =>
    obtain ⟨request, next⟩ := head
    rw [count]
    unfold send
    split <;> rw [Nat.zero_add] <;> exact ih

#print axioms recoverReceipt
#print axioms rejectChange
#print axioms noMoreDispatches
end Shipments
