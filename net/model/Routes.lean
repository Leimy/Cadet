namespace Keel.Routes

-- The high byte is the locally administered 02 prefix. The switch
-- refuses new assignments before the five-byte counter could wrap.
abbrev Serial := Fin (2^40)
def address (n : Serial) : Nat := 2 * 2^40 + n.val

theorem unique (a b : Serial) (h : address a = address b) : a = b :=
  Fin.ext (Nat.add_left_cancel h)

-- A slot belongs to one live attachment. Detach empties it, and any
-- subsequent allocation must have a strictly larger serial number.
def accepts (slot : Option Serial) (wire : Nat) : Prop :=
  match slot with
  | none => False
  | some n => address n = wire

theorem late (old : Serial) (slot : Option Serial)
    (fresh : ∀ n, slot = some n → old.val < n.val) :
    ¬ accepts slot (address old) := by
  cases slot with
  | none => exact fun h => h
  | some n =>
    intro h
    have same := unique n old h
    exact Nat.lt_irrefl old.val (same ▸ fresh n rfl : old.val < old.val)

#print axioms unique
#print axioms late
end Keel.Routes
