import Init

namespace Keel.Station

inductive Group where
  | drawing
  | network
  deriving DecidableEq

def channel (g : Group) (i : Fin 4) : Nat :=
  match g with
  | .drawing => i.val
  | .network => 4 + i.val

theorem distinct (i j : Fin 4) : channel .drawing i ≠ channel .network j := by
  exact Nat.ne_of_lt (Nat.lt_of_lt_of_le i.isLt (Nat.le_add_right 4 j.val))

-- Project a serialized dispatch history onto one sponsor's counter.
-- Pauses, waits and denied turns can be represented by a zero charge.
structure Turn where
  group : Group
  cost : Nat

def debit (owner : Group) (left : Nat) (t : Turn) : Nat :=
  if t.group = owner then left - t.cost else left

theorem unchanged (g : Group) (left : Nat) (ts : List Turn)
    (other : ∀ t ∈ ts, t.group ≠ g) :
    ts.foldl (debit g) left = left := by
  induction ts with
  | nil => rfl
  | cons t ts ih =>
    have h : t.group ≠ g := other t (List.mem_cons_self ..)
    rw [List.foldl_cons, debit, if_neg h]
    exact ih (fun t' p => other t' (List.mem_cons_of_mem _ p))

#print axioms distinct
#print axioms unchanged
end Keel.Station
