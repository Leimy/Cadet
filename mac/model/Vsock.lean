import Init

namespace Cadet.Vsock

-- Offsets within the 8-page Console_Window grant, in bytes. A device
-- conforming to these split rings may touch any byte in a posted span.
inductive Span : Nat → Nat → Prop
  | descriptors (q : Nat) (hq : q < 3) : Span (4096*q) 128
  | available (q : Nat) (hq : q < 3) : Span (4096*q + 256) 22
  | used (q : Nat) (hq : q < 3) : Span (4096*q + 512) 70
  | event : Span 10240 4
  | rx : Span 12288 16384
  | tx (payload : Nat) (fits : payload ≤ 3808) : Span 28672 (44 + payload)

private theorem fits {o n : Nat} (s : Span o n) : o + n ≤ 32768 := by
  cases s with
  | descriptors q h =>
    exact Nat.le_trans (Nat.add_le_add_right (Nat.mul_le_mul_left 4096
      (show q ≤ 2 from Nat.le_of_lt_succ h)) 128) (by decide)
  | available q h =>
    exact Nat.le_trans (Nat.add_le_add_right (Nat.add_le_add_right
      (Nat.mul_le_mul_left 4096 (show q ≤ 2 from Nat.le_of_lt_succ h)) 256) 22) (by decide)
  | used q h =>
    exact Nat.le_trans (Nat.add_le_add_right (Nat.add_le_add_right
      (Nat.mul_le_mul_left 4096 (show q ≤ 2 from Nat.le_of_lt_succ h)) 512) 70) (by decide)
  | event | rx => decide
  | tx _ h =>
    exact Nat.le_trans (Nat.add_le_add_left (Nat.add_le_add_left h 44) 28672) (by decide)

-- No truncation in the low 32-bit queue registers. The CPU alias of
-- that byte is inside the eight mapped leaves, after the four MMIO pages.
theorem grant (offset length i : Nat) (posted : Span offset length) (byte : i < length) :
    0x70420000 + offset + i < 0x70428000 ∧
    0x70420000 + offset + i < 2^32 ∧
    0x400d4000 + offset + i < 0x400dc000 := by
  have within := Nat.lt_of_lt_of_le (Nat.add_lt_add_left byte offset) (fits posted)
  have phys : 0x70420000 + offset + i < 0x70428000 := by
    rw [Nat.add_assoc]
    exact Nat.add_lt_add_left within 0x70420000
  refine ⟨phys, Nat.lt_trans phys (by decide), ?_⟩
  rw [Nat.add_assoc]
  exact Nat.add_lt_add_left within 0x400d4000

-- The used length is device supplied. Only the validated suffix after
-- the header may be read. It cannot extend into the transmit page.
theorem receive (n cursor : Nat) (valid : n ≤ 16384)
    (header : 44 ≤ cursor) (pending : cursor < n) :
    12288 + 44 ≤ 12288 + cursor ∧ 12288 + cursor < 28672 := by
  exact ⟨Nat.add_le_add_left header 12288,
    Nat.add_lt_add_left (Nat.lt_of_lt_of_le pending valid) 12288⟩

-- A reset request precedes this finite trace of device status reads.
-- Neither driver death nor a timeout is a reset acknowledgement.
def mayScrub : List Nat → Bool
  | [] => false
  | r :: rs => if r = 0 then true else mayScrub rs

theorem quarantine (reads : List Nat) (busy : 0 ∉ reads) : mayScrub reads = false := by
  induction reads with
  | nil => rfl
  | cons r rs ih =>
    have nz : r ≠ 0 := by
      intro eq
      subst r
      exact busy (List.Mem.head _)
    have rest : 0 ∉ rs := fun h => busy (List.Mem.tail _ h)
    exact (if_neg nz).trans (ih rest)

-- Project the port check before credit updates and payload delivery.
def delivered (current : Nat) : List (Nat × Nat) → List Nat
  | [] => []
  | (port, value) :: xs =>
    if port = current then value :: delivered current xs else delivered current xs

theorem oldStream (current retired : Nat) (fresh : retired ≠ current)
    (bytes : List Nat) (later : List (Nat × Nat)) :
    delivered current (bytes.map (fun b => (retired,b)) ++ later) = delivered current later := by
  induction bytes with
  | nil => rfl
  | cons b bs ih =>
    exact (if_neg fresh).trans ih

-- A session caches one complete request and its answer. The sequence is
-- owned by the coordinator and survives reissue. Model only complete frames.
structure Request where
  seq : Nat
  body : List Nat
  deriving DecidableEq

structure Cache where
  last : Request
  answer : List Nat
  effects : Nat

def applyBatch (c : Cache) (q : Request) (bytes : List Nat) : Option Cache :=
  if q = c.last then some c
  else if q.seq = c.last.seq + 1 then some ⟨q, bytes, c.effects + 1⟩
  else none

theorem replay (c : Cache) (q : Request) (first later : List Nat)
    (next : q.seq = c.last.seq + 1) :
    let done : Cache := ⟨q, first, c.effects + 1⟩
    applyBatch c q first = some done ∧ applyBatch done q later = some done := by
  have ne : q ≠ c.last := by
    intro eq
    subst q
    exact (Nat.succ_ne_self _ next.symm)
  exact ⟨(if_neg ne).trans (if_pos next), if_pos rfl⟩

theorem rejectChanged (c : Cache) (q : Request) (bytes : List Nat)
    (same : q.seq = c.last.seq) (different : q ≠ c.last) :
    applyBatch c q bytes = none := by
  have old : q.seq ≠ c.last.seq + 1 := fun h => Nat.succ_ne_self _ (h.symm.trans same)
  exact (if_neg different).trans (if_neg old)

#print axioms replay
#print axioms rejectChanged
#print axioms quarantine
#print axioms oldStream
#print axioms grant
#print axioms receive
end Cadet.Vsock
