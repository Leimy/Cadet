import Init

namespace Channel

-- Two cells, alternating with each new sequence.
def cell : Nat → Bool
  | 0 => true
  | n+1 => !(cell n)

private theorem adjacent (n : Nat) : cell n ≠ cell (n+1) := by
  change cell n ≠ (!(cell n))
  cases cell n <;> decide

-- For any sequence numbers before wrap, a producer respecting two
-- credits can only reuse cells whose previous reply it already consumed.
theorem reuse (previous next ack : Nat) (older : previous < next)
    (same : cell previous = cell next) (space : next ≤ ack + 2) :
    previous ≤ ack := by
  have gap : previous + 1 < next := by
    apply Nat.lt_of_le_of_ne older
    intro eq
    rw [← eq] at same
    exact adjacent previous same
  exact Nat.le_of_succ_le_succ (Nat.le_of_succ_le_succ (Nat.le_trans gap space))

#print axioms reuse
end Channel
