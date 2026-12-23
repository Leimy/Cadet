import Init

namespace Keel.Affinity

-- QEMU virt GICv3, using the same 16-target grouping as PSCI CPU_ON.
def affinity (cpu : Fin 36) : Nat := (cpu.val / 16) * 256 + cpu.val % 16
def wake (cpu : Fin 36) : Nat :=
  (1 <<< 24) ||| ((cpu.val >>> 4) <<< 16) ||| (1 <<< (cpu.val &&& 15))

-- Decode the group and test the target bit using the recipient's MPIDR.
def selected (sgi mpidr : Nat) : Bool :=
  (sgi >>> 24 == 1) && ((sgi >>> 16) &&& 255 == mpidr / 256) &&
  sgi.testBit (mpidr % 256)

-- Includes the CPU 15/16 and 31/32 boundaries and every smaller prefix.
set_option maxHeartbeats 3000000 in
theorem unique_target : ∀ dst cpu : Fin 36,
    selected (wake dst) (affinity cpu) = decide (dst = cpu) := by
  decide +kernel

#print axioms unique_target
end Keel.Affinity
