import Init

namespace StationBook

-- The guest rolls an unsettled hold into the forfeited total before
-- funding a new grant. Only the shortfall is new sponsor funding.
def recover (funded spent lost held grant : Nat) : Nat × Nat :=
  (max funded (spent + (lost + held) + grant), lost + held)

theorem recoveryBacked (funded spent lost held grant : Nat) :
    let next := recover funded spent lost held grant
    spent + next.2 + grant ≤ next.1 ∧ next.2 = lost + held := by
  exact ⟨Nat.le_max_right _ _, rfl⟩

theorem refundReused (funded spent lost grant : Nat)
    (enough : spent + lost + grant ≤ funded) :
    recover funded spent lost 0 grant = (funded, lost) := by
  simp [recover, Nat.max_eq_left enough]

#print axioms recoveryBacked
#print axioms refundReused
end StationBook
