import Init

namespace Widgets

-- Both actors may commit locally while separated.
theorem concurrentSales (stock booked held localSold remoteSale sale : Nat)
    (counter : booked + held + remoteSale ≤ stock)
    (clerk : localSold + sale ≤ held) :
    booked + remoteSale + (localSold + sale) ≤ stock := by
  rw [Nat.add_right_comm]
  exact Nat.le_trans (Nat.add_le_add_right (Nat.add_le_add_left clerk booked) _) counter

-- The Station releases exactly the unspent quantity at close.
theorem close (stock booked held used : Nat)
    (backed : booked + held ≤ stock) (valid : used ≤ held) :
    booked + used ≤ stock ∧
    stock - (booked + used) = stock - (booked + held) + (held - used) := by
  refine ⟨Nat.le_trans (Nat.add_le_add_left valid _) backed, ?_⟩
  have partition : booked + used + (held - used) = booked + held := by
    rw [Nat.add_assoc, Nat.add_sub_of_le valid]
  have enough : held - used ≤ stock - (booked + used) := by
    apply Nat.le_sub_of_add_le
    rw [Nat.add_comm, partition]
    exact backed
  exact (Nat.sub_add_cancel enough).symm.trans (by rw [Nat.sub_sub, partition])

-- Install requires a strictly newer epoch. Compaction leaves the floor intact.
theorem noRevival (grant floor current : Nat)
    (sealedGrant : grant ≤ floor) (monotone : floor ≤ current) :
    ¬ current < grant :=
  Nat.not_lt_of_ge (Nat.le_trans sealedGrant monotone)

-- One numbered ticket per line in the step that advances the epoch.
def publish (request current : Nat) (lines : List Nat)
    (rows : List (Nat × Nat × Nat)) : Nat × List (Nat × Nat × Nat) :=
  if request = current then
    (current + 1, rows ++ lines.zipIdx.map (fun (qty, i) => (current, i+1, qty)))
  else (current, rows)

theorem onePerLine (epoch : Nat) (lines : List Nat) (rows : List (Nat × Nat × Nat)) :
    (publish epoch epoch lines rows).2.length = rows.length + lines.length := by
  simp [publish]

theorem retryPreservesWork (epoch now : Nat) (lines : List Nat)
    (rows : List (Nat × Nat × Nat)) (closed : epoch < now) :
    publish epoch now lines rows = (now, rows) := by
  simp [publish, Nat.ne_of_lt closed]

#print axioms onePerLine
#print axioms retryPreservesWork
#print axioms concurrentSales
#print axioms close
#print axioms noRevival
end Widgets
