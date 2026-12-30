import Init

namespace Keel.Translation

-- An entry includes the root generation, VA, physical frame and rights.
-- The set of entries for a tag is its complete current translation map.
-- At trap-lock boundaries a CPU can only walk a currently selected root.
variable {CPU Tag Entry : Type}
abbrev Map (T E : Type) := T → E → Prop
abbrev Cache (C T E : Type) := C → T → E → Prop

inductive Reachable : Map Tag Entry → Cache CPU Tag Entry → Prop where
  | boot : Reachable (fun _ _ => False) (fun _ _ _ => False)
  -- Dispatch, migration, idle and eviction can only keep existing entries.
  | keep {m s t} (before : Reachable m s)
      (subset : ∀ c a e, t c a e → s c a e) : Reachable m t
  -- Includes speculative fills. Detach and the TLBI completion barrier
  -- exclude an old walk completing against a retired incarnation.
  | fill {m s c a e} (before : Reachable m s) (valid : m a e) :
      Reachable m (fun d b x => s d b x ∨ (d = c ∧ b = a ∧ x = e))
  -- Preparation may add pages to an unused tag only.
  | bind {m s a} (before : Reachable m s) (empty : ∀ e, ¬ m a e)
      (pages : Entry → Prop) :
      Reachable (fun b e => (b ≠ a ∧ m b e) ∨ (b = a ∧ pages e)) s
  -- Retire clears the whole map. Close_Board keeps the other leaves.
  -- ASIDE1IS synchronously evicts the tag on every PE in either case.
  | revoke {m s} (before : Reachable m s) (a : Tag) (keepPage : Entry → Prop) :
      Reachable (fun b e => m b e ∧ (b ≠ a ∨ keepPage e))
                (fun c b e => s c b e ∧ b ≠ a)

theorem fresh {m : Map Tag Entry} {s : Cache CPU Tag Entry}
    (h : Reachable m s) : ∀ c a e, s c a e → m a e := by
  induction h with
  | boot => exact fun _ _ _ h => h
  | keep _ subset ih => exact fun c a e h => ih c a e (subset c a e h)
  | fill _ valid ih =>
    intro c a e hit
    rcases hit with old | ⟨_, rfl, rfl⟩
    · exact ih c a e old
    · exact valid
  | bind _ empty _ ih =>
    intro c a e hit
    have old := ih c a e hit
    exact Or.inl ⟨fun eq => empty e (eq ▸ old), old⟩
  | revoke _ _ _ ih => exact fun c a e h => ⟨ih c a e h.1, Or.inl h.2⟩

-- Any number of reuses, including different roots on another CPU.
theorem noZombie {m : Map Tag Entry} {s : Cache CPU Tag Entry}
    (h : Reachable m s) (a : Tag) (e : Entry) (gone : ¬ m a e) :
    ∀ c, ¬ s c a e := fun c hit => gone (fresh h c a e hit)

-- A new root may map the same virtual address with fewer rights.
-- The old entry cannot survive even if the new page has the same PA.
theorem rebind {m : Map Tag Entry} {s : Cache CPU Tag Entry}
    (h : Reachable m s) (a : Tag) (pages : Entry → Prop) :
    Reachable (fun b e =>
      (b ≠ a ∧ (m b e ∧ (b ≠ a ∨ False))) ∨ (b = a ∧ pages e))
      (fun c b e => s c b e ∧ b ≠ a) := by
  apply Reachable.bind (Reachable.revoke h a (fun _ => False))
  intro e old
  exact old.2.elim (fun ne => ne rfl) id

#print axioms rebind
#print axioms noZombie
end Keel.Translation
