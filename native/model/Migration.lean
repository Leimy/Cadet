import Init

/- A trace of dispatched intervals for any finite number of CPUs and tickets.
   The ticket identifies an immutable grant. We assume the stop reports are
   authentic, ordered and unique. No ordering of different tickets is needed. -/
namespace Keel.Migration

structure Slice where
  ticket : Nat
  cpu : Nat
  start : Nat
  stop : Nat

def ticks (j : Nat) (s : Slice) : Nat :=
  if s.ticket = j then s.stop - s.start else 0

def used (j : Nat) : List Slice → Nat
  | [] => 0
  | s :: rest => ticks j s + used j rest

-- Each stop charges up to what remains. No fresh grant on resumption.
def bill (j cap : Nat) : List Slice → Nat
  | [] => 0
  | s :: rest => min cap (ticks j s) + bill j (cap - ticks j s) rest

-- Elementary arithmetic by induction keeps the checked results axiom-free.
private theorem splitCap (a b : Nat) : min a b + (a - b) = a := by
  induction b generalizing a with
  | zero =>
    cases a with
    | zero => rfl
    | succ a => rw [Nat.min_def, if_neg (Nat.not_succ_le_zero a), Nat.zero_add]; rfl
  | succ b ih =>
    cases a with
    | zero => rw [Nat.min_def, if_pos (Nat.zero_le _), Nat.zero_sub]
    | succ a =>
      have step : min (a+1) (b+1) = min a b + 1 := by
        rw [Nat.min_def, Nat.min_def]
        by_cases h : a ≤ b
        · rw [if_pos h, if_pos (Nat.succ_le_succ h)]
        · rw [if_neg h, if_neg (fun e => h (Nat.le_of_succ_le_succ e))]
      rw [step, Nat.succ_sub_succ_eq_sub, Nat.succ_add, ih]

private theorem subtract (a b c : Nat) : a - b - c = a - (b+c) := by
  induction c with
  | zero => rfl
  | succ c ih =>
    exact (Nat.sub_succ (a-b) c).trans ((congrArg Nat.pred ih).trans (Nat.sub_succ a (b+c)).symm)

private theorem cancel (a b c : Nat) (h : a + c = b + c) : a = b := by
  induction c with
  | zero => exact h
  | succ c ih => exact ih (Nat.succ.inj h)

private theorem gap (k a b : Nat) : k + a - (k + b) = a - b := by
  induction k with
  | zero => rw [Nat.zero_add, Nat.zero_add]
  | succ k ih => rw [Nat.succ_add, Nat.succ_add, Nat.succ_sub_succ_eq_sub, ih]

theorem conserved (j cap : Nat) (xs : List Slice) :
    bill j cap xs + (cap - used j xs) = cap := by
  induction xs generalizing cap with
  | nil => exact Nat.zero_add cap
  | cons s xs ih =>
    change min cap (ticks j s) + bill j (cap - ticks j s) xs +
      (cap - (ticks j s + used j xs)) = cap
    rw [Nat.add_assoc, ← subtract, ih]
    exact splitCap _ _

theorem oneCap (j cap : Nat) (xs : List Slice) :
    bill j cap xs = min cap (used j xs) := by
  exact cancel _ _ _ ((conserved j cap xs).trans (splitCap cap (used j xs)).symm)

theorem unrelated (j cap : Nat) (s : Slice) (xs : List Slice) (h : s.ticket ≠ j) :
    bill j cap (s :: xs) = bill j cap xs := by
  rw [oneCap, oneCap, used, ticks, if_neg h, Nat.zero_add]

-- Move each slice independently to any CPU and shift its start and stop
-- by the same amount. Changing time off CPU cannot affect the debit.
def move (cpu lag : Slice → Nat) (s : Slice) : Slice :=
  {s with cpu := cpu s, start := lag s + s.start, stop := lag s + s.stop}

theorem migration (j cap : Nat) (xs : List Slice) (cpu lag : Slice → Nat) :
    bill j cap (xs.map (move cpu lag)) = bill j cap xs := by
  have same : used j (xs.map (move cpu lag)) = used j xs := by
    induction xs with
    | nil => rfl
    | cons s xs ih =>
      rw [List.map_cons, used, used, ih]
      have step : ticks j (move cpu lag s) = ticks j s := by
        change (if s.ticket = j then lag s + s.stop - (lag s + s.start) else 0) = _
        rw [gap]
        rfl
      rw [step]
  rw [oneCap, oneCap, same]

def withoutPolicies (policy : Nat → Bool) : List Slice → List Slice
  | [] => []
  | s :: xs =>
    if policy s.ticket then withoutPolicies policy xs else s :: withoutPolicies policy xs

-- Delete all policy intervals, even across multiple live replacements.
-- The clerk's charge is unchanged if its ticket is never a service ticket.
theorem separatePolicies (j cap : Nat) (xs : List Slice) (policy : Nat → Bool)
    (clerk : policy j = false) :
    bill j cap (withoutPolicies policy xs) = bill j cap xs := by
  rw [oneCap, oneCap]
  apply congrArg (min cap)
  induction xs with
  | nil => rfl
  | cons s xs ih =>
    cases h : policy s.ticket with
    | false =>
      rw [withoutPolicies, h, if_neg (by decide), used, used, ih]
    | true =>
      have other : s.ticket ≠ j := by
        intro eq
        rw [eq, clerk] at h
        contradiction
      rw [withoutPolicies, h, if_pos rfl, ih, used, ticks, if_neg other, Nat.zero_add]

-- A deadline applies independently to each call before grant accounting.
-- A missed call can consume at most the deadline, even with IRQ overshoot.
def callDebit (credit deadline elapsed : Nat) : Nat :=
  min credit (min deadline elapsed)

theorem missedCall (credit deadline elapsed : Nat) (late : deadline ≤ elapsed) :
    callDebit credit deadline elapsed + (credit - deadline) = credit := by
  rw [callDebit, @Nat.min_def deadline elapsed, if_pos late]
  exact splitCap credit deadline

theorem shorterGrant (credit deadline elapsed : Nat)
    (small : credit ≤ deadline) (expired : credit ≤ elapsed) :
    callDebit credit deadline elapsed = credit := by
  rw [callDebit, @Nat.min_def deadline elapsed]
  split
  · rw [Nat.min_def, if_pos small]
  · rw [Nat.min_def, if_pos expired]

-- Two CPUs may report overlapping intervals in either order. The ticket
-- still pays the same capped total for any interleaving of their logs.
inductive Interleave : List Slice → List Slice → List Slice → Prop
  | empty : Interleave [] [] []
  | left {xs ys zs} (s : Slice) : Interleave xs ys zs → Interleave (s :: xs) ys (s :: zs)
  | right {xs ys zs} (s : Slice) : Interleave xs ys zs → Interleave xs (s :: ys) (s :: zs)

theorem concurrentBill (j cap : Nat) (xs ys zs : List Slice) (merge : Interleave xs ys zs) :
    bill j cap zs = min cap (used j xs + used j ys) := by
  rw [oneCap]
  apply congrArg (min cap)
  induction merge with
  | empty => rfl
  | left s _ ih => rw [used, used, ih, Nat.add_assoc]
  | right s _ ih => rw [used, used, ih, Nat.add_left_comm]

-- Linearize resume attempts at the kernel's compare-and-exchange. Each
-- success contributes its measured interval and advances the generation.
-- There is no wrap or reuse. Rejected proposals contribute no interval.
def accepted (g : Nat) : List (Nat × Slice) → List Slice
  | [] => []
  | (k, s) :: xs =>
    if k = g then s :: accepted (g+1) xs else accepted g xs

def eraseToken (old : Nat) : List (Nat × Slice) → List (Nat × Slice)
  | [] => []
  | (k, s) :: xs =>
    if k = old then eraseToken old xs else (k, s) :: eraseToken old xs

private theorem obsolete (old g : Nat) (xs : List (Nat × Slice)) (lt : old < g) :
    accepted g (eraseToken old xs) = accepted g xs := by
  induction xs generalizing g with
  | nil => rfl
  | cons a xs ih =>
    obtain ⟨k, s⟩ := a
    by_cases h : k = old
    · subst k
      rw [eraseToken, if_pos rfl, accepted, if_neg (Nat.ne_of_lt lt), ih g lt]
    · rw [eraseToken, if_neg h, accepted, accepted]
      by_cases eq : k = g
      · rw [if_pos eq, if_pos eq, ih (g+1) (Nat.lt_succ_of_lt lt)]
      · rw [if_neg eq, if_neg eq, ih g lt]

-- After either CPU wins, deleting every later attempt at the same
-- generation preserves every sponsor's bill, even across later turns.
theorem noReplay (j cap g : Nat) (winner : Slice) (xs : List (Nat × Slice)) :
    bill j cap (accepted g ((g, winner) :: xs)) =
    bill j cap (winner :: accepted (g+1) (eraseToken g xs)) := by
  rw [accepted, if_pos rfl, obsolete g (g+1) xs (Nat.lt_succ_self g)]

-- A checkpoint retains the original account. Debit the surviving prefix
-- and pass only its remainder to the replacement. No lost interval is
-- included. The execution log can span arbitrarily many CPUs.
private theorem splitBill (j cap : Nat) (xs ys : List Slice) :
    bill j cap (xs ++ ys) =
      bill j cap xs + bill j (cap - used j xs) ys := by
  induction xs generalizing cap with
  | nil => rw [List.nil_append, bill, used, Nat.zero_add, Nat.sub_zero]
  | cons s xs ih =>
    rw [List.cons_append, bill, ih, bill, used, subtract, Nat.add_assoc]

-- After fencing g, any later proposals from that CPU with token g
-- disappear from the bill, even after more turns have completed.
theorem fencedBill (j cap g : Nat) (prefixLog : List Slice)
    (later : List (Nat × Slice)) :
    bill j cap (prefixLog ++ accepted (g+1) later) =
      bill j cap prefixLog +
        bill j (cap - used j prefixLog) (accepted (g+1) (eraseToken g later)) := by
  rw [splitBill, obsolete g (g+1) later (Nat.lt_succ_self g)]

-- The timer can arrive after the last tick. Given an exhausted first
-- epoch, that overrun cannot reduce the refund for the second epoch.
theorem renewedGrant (old fresh cap refill : Nat) (before after : List Slice)
    (empty : cap ≤ used old before) :
    bill old cap before + bill fresh refill after + (refill - used fresh after)
      = cap + refill := by
  rw [oneCap old, Nat.min_def, if_pos empty, Nat.add_assoc, conserved]

#print axioms renewedGrant
#print axioms fencedBill
#print axioms noReplay
#print axioms concurrentBill
#print axioms missedCall
#print axioms shorterGrant
#print axioms separatePolicies
#print axioms conserved
#print axioms oneCap
#print axioms unrelated
#print axioms migration
end Keel.Migration
