import Init

namespace Keel.Claim

-- A claim lasts from publication in Send through saving the turn in Stop.
-- CPU 0's own resume record is outside this relation. A delayed wake or a
-- denied request leaves the set of worker claims unchanged.
variable {CPU Actor : Type}

inductive Reachable : (CPU → Actor → Prop) → Prop where
  | boot : Reachable (fun _ _ => False)
  | send {s : CPU → Actor → Prop} {c : CPU} {a : Actor}
      (before : Reachable s)
      (idle : ∀ b, ¬ s c b) (ready : ∀ d, ¬ s d a) :
      Reachable (fun d b => s d b ∨ (d = c ∧ b = a))
  | stop {s : CPU → Actor → Prop} {c : CPU} {a : Actor}
      (before : Reachable s) (held : s c a) :
      Reachable (fun d b => s d b ∧ ¬ (d = c ∧ b = a))

-- Each CPU has at most one actor and each actor at most one CPU.
-- The sets are arbitrary and the number of successive turns is unbounded.
theorem exclusive {s : CPU → Actor → Prop} (h : Reachable s) :
    ∀ c a d b, s c a → s d b → (c = d → a = b) ∧ (a = b → c = d) := by
  induction h with
  | boot => exact fun _ _ _ _ impossible => False.elim impossible
  | send _ idle ready ih =>
    intro c a d b first second
    rcases first with old | ⟨hc, ha⟩
    · rcases second with other | ⟨hd, hb⟩
      · exact ih c a d b old other
      · exact ⟨fun same => False.elim (idle a ((same.trans hd) ▸ old)),
               fun same => False.elim (ready c ((same.trans hb) ▸ old))⟩
    · rcases second with other | ⟨hd, hb⟩
      · exact ⟨fun same => False.elim (idle b ((same.symm.trans hc) ▸ other)),
               fun same => False.elim (ready d ((same.symm.trans ha) ▸ other))⟩
      · exact ⟨fun _ => ha.trans hb.symm, fun _ => hc.trans hd.symm⟩
  | stop _ _ ih =>
    exact fun c a d b first second => ih c a d b first.1 second.1

#print axioms exclusive
end Keel.Claim
