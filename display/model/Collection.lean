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
end Collection
