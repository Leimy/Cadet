import Init

namespace Keel.Wake

-- A single interval between queue scans. "arm" attempts the transition
-- from active to waiting. The first kick replaces either with rescan.
inductive Flag where
  | active
  | waiting
  | rescan

def arm : Flag → Flag
  | .active => .waiting
  | f => f

def kick : Flag → Nat
  | .waiting => 1
  | _ => 0

-- Each producer sees the old state in its atomic exchange. Count SGIs.
def burst (f : Flag) : Nat → Flag × Nat
  | 0 => (f, 0)
  | n + 1 =>
    let rest := burst .rescan n
    (rest.1, kick f + rest.2)

private theorem repeated (n : Nat) : burst .rescan n = (.rescan, 0) := by
  induction n with
  | zero => rfl
  | succ n ih => rw [burst, ih]; rfl

-- Any number of runnable publications can race the idle transition.
-- An earlier kick prevents the wait. Otherwise the first later kick
-- raises exactly one interrupt. Both paths leave a rescan pending.
theorem wake (early late : Nat) (work : 0 < early + late) :
    let first := burst .active early
    let last := burst (arm first.1) late
    last.1 = .rescan ∧ first.2 + last.2 = (if early = 0 then 1 else 0) := by
  cases early with
  | zero =>
    cases late with
    | zero => exact False.elim (Nat.lt_irrefl 0 work)
    | succ n =>
      change (burst .waiting (n+1)).1 = .rescan ∧ 0 + (burst .waiting (n+1)).2 = 1
      rw [burst, repeated]
      exact ⟨rfl, rfl⟩
  | succ n =>
    have first : burst .active (n+1) = (.rescan, 0) := by
      rw [burst, repeated]
      rfl
    rw [first]
    change (burst .rescan late).1 = .rescan ∧ 0 + (burst .rescan late).2 = 0
    rw [repeated]
    exact ⟨rfl, rfl⟩

#print axioms wake
end Keel.Wake
