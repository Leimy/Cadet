import Init

namespace Keel.Idle

-- Between one visit's final input check and the next visit, an arbitrary
-- number of producers may request service on either side of release.
inductive Gate where
  | vacant
  | visiting
  | recheck

-- Count new owners. The exchange marks a recheck even if it took ownership.
def claim : Gate → Nat
  | .vacant => 1
  | _ => 0

def visits (g : Gate) : Nat → Gate × Nat
  | 0 => (g, 0)
  | n + 1 =>
    let rest := visits .recheck n
    (rest.1, claim g + rest.2)

-- The owner may leave only if its compare-and-swap succeeded.
def release : Gate → Gate × Nat
  | .recheck => (.recheck, 1)
  | _ => (.vacant, 0)

private theorem latched (n : Nat) : visits .recheck n = (.recheck, 0) := by
  induction n with
  | zero => rfl
  | succ n ih => rw [visits, ih]; rfl

-- No pending work means no further visit. Otherwise exactly one CPU
-- is responsible, either the previous owner or the first new caller.
theorem handoff (early late : Nat) :
    let before := visits .visiting early
    let owner := release before.1
    let after := visits owner.1 late
    (after.1, before.2 + owner.2 + after.2) =
      (match early, late with
       | 0, 0 => (.vacant, 0)
       | _, _ => (.recheck, 1)) := by
  cases early with
  | zero =>
    cases late with
    | zero => rfl
    | succ n =>
      change ((visits .vacant (n+1)).1, 0 + (visits .vacant (n+1)).2) = _
      rw [visits, latched]
      rfl
  | succ n =>
    have first : visits .visiting (n+1) = (.recheck, 0) := by
      rw [visits, latched]
      rfl
    rw [first]
    change ((visits .recheck late).1, 1 + (visits .recheck late).2) = _
    rw [latched]
    rfl

#print axioms handoff
end Keel.Idle
