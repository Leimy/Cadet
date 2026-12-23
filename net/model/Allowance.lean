import Init

namespace Keel.Allowance

-- The observation is late by 'late' ticks. refresh() advances the saved
-- boundary, independent of how often the machine has been awake.
def advance (late period : Nat) := (late / period + 1) * period

-- The last boundary is at or before the observation, the next strictly
-- after. No drift, even for an exact multiple or arbitrarily long sleep.
theorem firstFuture (late period : Nat) (positive : 0 < period) :
    late / period * period ≤ late ∧
    late < advance late period ∧ advance late period ≤ late + period := by
  have past := Nat.div_mul_le_self late period
  have future := Nat.mod_lt late positive
  have parts := Nat.mod_add_div late period
  rw [Nat.mul_comm period] at parts
  rw [advance, Nat.succ_mul]
  exact ⟨past, by
    have bound := Nat.add_lt_add_right future (late / period * period)
    rw [parts, Nat.add_comm period] at bound
    exact bound, Nat.add_le_add_right past period⟩

-- A period refresh overwrites both balances. With no intervening
-- dispatch or control command, an arbitrary positive number of refreshes
-- has the same effect on spendable credit as one.
def periodic (caps initial : Nat × Nat) : Nat → Nat × Nat
  | 0 => initial
  | n+1 => periodic caps caps n

theorem noBanking (caps initial : Nat × Nat) (n : Nat) :
    periodic caps initial (n+1) = caps := by
  induction n generalizing initial with
  | zero => rfl
  | succ n ih => exact ih caps

#print axioms firstFuture
#print axioms noBanking

end Keel.Allowance
