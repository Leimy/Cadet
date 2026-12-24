namespace Shared

-- The single-key guard inside the Station's serialized commit.
def accepts (inherited present : Bool) (observed cut rev : Nat) : Prop :=
  if inherited then present = true ∧ rev = observed
  else present = false ∧ rev ≤ cut

theorem staleRefused (inherited present : Bool) (observed cut rev : Nat)
    (valid : observed ≤ cut) (newer : cut < rev) :
    ¬ accepts inherited present observed cut rev := by
  cases inherited
  · intro h
    exact (Nat.not_le_of_gt newer) h.2
  · intro h
    exact (Nat.not_le_of_gt newer) (h.2.symm ▸ valid)

#print axioms staleRefused
end Shared
