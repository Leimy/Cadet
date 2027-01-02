import Init

namespace Keel.Buffer

-- Project a dedicated physical block onto all CPUs. An effect can be a
-- writable translation, a pending refill or an outstanding store. The
-- locked transition abstracts break, ASIDE1IS + completion, then make.
variable {CPU Actor : Type}
abbrev Effects (C A : Type) := C → A → Nat → Prop

inductive Reachable : Actor → Nat → Effects CPU Actor → Prop where
  | init (a) : Reachable a 1 (fun _ _ _ => False)
  | use {a r s} (h : Reachable a r s) (c : CPU) :
      Reachable a r (fun d b v => s d b v ∨ (d = c ∧ b = a ∧ v = r))
  | evict {a r s t} (h : Reachable a r s)
      (subset : ∀ c b v, t c b v → s c b v) : Reachable a r t
  -- The architectural assumption excludes every effect of the departing
  -- identity, on every CPU. Effects of other identities are untouched.
  | move {a b r s} (h : Reachable a r s) (different : a ≠ b) :
      Reachable b (r+1) (fun c x v => s c x v ∧ x ≠ a)

theorem exclusive {a r} {s : Effects CPU Actor} (h : Reachable a r s) :
    ∀ c b v, s c b v → b = a ∧ v = r := by
  induction h with
  | init => exact fun _ _ _ impossible => False.elim impossible
  | use _ _ ih =>
    intro c b v hit
    cases hit with
    | inl old => exact ih c b v old
    | inr new => exact new.2
  | evict _ subset ih => exact fun c b v hit => ih c b v (subset c b v hit)
  | move _ _ ih =>
    intro c b v hit
    exact False.elim (hit.2 (ih c b v hit.1).1)

-- A store can use a fresh walk through the current leaf or a residual
-- effect. The latter also covers stores already in flight at handoff.
def MayWrite (a : Actor) (r : Nat) (s : Effects CPU Actor) (c : CPU) (b : Actor) (v : Nat) :=
  (b = a ∧ v = r) ∨ s c b v

theorem noZombie {a r} {s : Effects CPU Actor} (h : Reachable a r s)
    (c : CPU) (b : Actor) (v : Nat) (old : b ≠ a ∨ v ≠ r) : ¬ MayWrite a r s c b v := by
  intro hit
  have current := hit.elim id (exclusive h c b v)
  exact old.elim (fun ne => ne current.1) (fun ne => ne current.2)

-- Even after a round trip to the same actor the original revision is stale.
theorem returned {a b r} {s : Effects CPU Actor} (h : Reachable a r s)
    (ab : a ≠ b) (c : CPU) :
    ¬ MayWrite a (r + 1 + 1) (fun d x v => (s d x v ∧ x ≠ a) ∧ x ≠ b) c a r :=
  noZombie ((h.move ab).move (Ne.symm ab)) c a r
    (Or.inr (Nat.ne_of_lt (Nat.lt_succ_of_lt (Nat.lt_succ_self r))))

#print axioms exclusive
#print axioms noZombie
#print axioms returned
end Keel.Buffer
