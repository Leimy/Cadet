namespace Collection

-- The journal revision increases even on a checkpoint with no new events.
def write (current seen : Nat) : Option Nat :=
  if current = seen then some (current+1) else none

theorem noRetry (current seen next : Nat) (h : write current seen = some next) :
    write next seen = none := by
  unfold write at *
  split at h
  · rename_i eq
    subst seen
    cases h
    exact if_neg (Nat.succ_ne_self _)
  · contradiction

#print axioms noRetry
-- A successful fresh decode is the only operation that changes the pin.
def install (old candidate : Nat) (fresh valid : Bool) : Nat :=
  if fresh && valid then candidate else old

theorem replayAfterFailure (old rejected rebound : Nat) :
    install (install old rejected true false) rebound false true = old := by
  rfl

#print axioms replayAfterFailure
-- For the third drawing slot, use whole milliseconds and cap at 50.
def extraGrant (owner loaded : Bool) (available : Nat) : Nat :=
  if owner && loaded then min available 50 else 0

theorem boundedStartup (owner loaded : Bool) (available : Nat)
    (paid : 0 < extraGrant owner loaded available) :
    owner = true ∧ loaded = true ∧ extraGrant owner loaded available ≤ available ∧
      extraGrant owner loaded available ≤ 50 := by
  cases owner
  · exact False.elim (Nat.lt_irrefl 0 paid)
  cases loaded
  · exact False.elim (Nat.lt_irrefl 0 paid)
  exact ⟨rfl, rfl, Nat.min_le_left _ _, Nat.min_le_right _ _⟩

#print axioms boundedStartup
-- The selection and remaining ticket after a durable claim.
def bootOnce (armed valid : Bool) : Bool × Bool := (armed && valid, false)

theorem noTrialRetry (armed valid nextValid : Bool) :
    (bootOnce (bootOnce armed valid).2 nextValid).1 = false ∧
    (bootOnce armed false).1 = false := by
  cases armed <;> exact ⟨rfl, rfl⟩

#print axioms noTrialRetry
end Collection
