import Init

namespace Keel.Device

-- Project the trap lock's linear history onto one boot resource. Zero
-- denotes no identity. Retiring a frame never unpins a physical device.
inductive Operation where
  | bind (target : Nat) (eligible : Bool)
  | retire
  | interrupt
  | arm (caller : Nat)

def step (bound : Nat) : Operation → Nat
  | .bind target eligible => if bound = 0 ∧ eligible then target else bound
  | _ => bound

def mayArm (bound caller : Nat) : Prop := bound ≠ 0 ∧ bound = caller

theorem pinned (id : Nat) (live : id ≠ 0) (ops : List Operation) :
    ops.foldl step id = id := by
  induction ops with
  | nil => rfl
  | cons op _ ih =>
    have stable : step id op = id := by
      cases op with
      | bind target eligible => exact if_neg (fun h => live h.1)
      | _ => rfl
    rw [List.foldl_cons, stable, ih]

-- Even a new execution in exactly the same slot has a fresh identity.
theorem noInheritance (id replacement : Nat) (live : id ≠ 0)
    (fresh : id ≠ replacement) (ops : List Operation) :
    ¬mayArm (ops.foldl step id) replacement := by
  rw [pinned id live ops]
  exact fun h => fresh h.2

-- Apple board RAM layout. Two ring pages followed by four RX pages and
-- one TX page. A buffer uses at most 2048 bytes within its own page.
theorem applePool (page offset length : Nat) (hp : page ≤ 4)
    (ho : offset = 8192 + 4096 * page) (hl : length ≤ 2048) :
    8192 ≤ offset ∧ offset + length ≤ 32768 ∧
    0x70400000 + offset + length ≤ 0x70413000 ∧
    0x70418000 + 8192 ≤ 0x70420000 := by
  omega

#print axioms applePool
#print axioms pinned
#print axioms noInheritance
end Keel.Device
