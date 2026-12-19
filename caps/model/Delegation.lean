import Init

/- An abstract extension to arbitrary depth within one revocation group.
   The two-actor demo only delegates a call right one step. -/
namespace Keel

inductive Right where
  | call | give | revoke

structure Handle where
  group : Nat
  seen : Nat
  allows : Right → Prop

inductive Derived (root : Handle) : Handle → Prop where
  | start : Derived root root
  | give {parent child : Handle} :
      Derived root parent →
      parent.allows .give →
      child.group = parent.group →
      child.seen = parent.seen →
      (∀ r, child.allows r → parent.allows r) →
      Derived root child

theorem lineage {root h : Handle} (d : Derived root h) :
    h.group = root.group ∧ h.seen = root.seen ∧
    ∀ r, h.allows r → root.allows r := by
  induction d with
  | start => exact ⟨rfl, rfl, fun _ a => a⟩
  | give _ _ g e subset ih =>
    exact ⟨g.trans ih.1, e.trans ih.2.1, fun r a => ih.2.2 r (subset r a)⟩

def live (current : Nat → Nat) (h : Handle) : Prop :=
  h.seen ≠ 0 ∧ h.seen = current h.group

theorem invalidate {root h : Handle} {current : Nat → Nat}
    (d : Derived root h) (changed : root.seen ≠ current root.group) :
    ¬ live current h := by
  intro active
  have eq := active.2
  rw [(lineage d).1, (lineage d).2.1] at eq
  exact changed eq

theorem noNewRevoker {root h : Handle}
    (d : Derived root h) (denied : ¬ root.allows .revoke) :
    ¬ h.allows .revoke :=
  fun r => denied ((lineage d).2.2 .revoke r)

#print axioms lineage
#print axioms invalidate
#print axioms noNewRevoker
end Keel
