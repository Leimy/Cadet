import Init

namespace Keel.Service

-- Project a stopped frame onto its cursor. A service Run first samples
-- time with elapsed zero. Time and credit are natural numbers here.
structure State where
  left : Nat
  cursor : Nat
  peer : Nat

def eligible (deadline now allowance : Nat) (s : State) : Nat :=
  if now < deadline then s.left else allowance

-- A successful Run can advance the frame, including to another cutoff.
-- A worker turn independently consumes a capped amount of its own credit.
inductive Event where
  | retry (now elapsed advance : Nat)
  | work (elapsed : Nat)

def step (deadline allowance : Nat) (s : State) : Event → State
  | .retry now elapsed advance =>
    let credit := eligible deadline now allowance s
    if credit = 0 then s else
      { s with left := credit - elapsed, cursor := s.cursor + advance }
  | .work elapsed => { s with peer := s.peer - elapsed }

def before (deadline : Nat) : Event → Prop
  | .retry now _ _ => now < deadline
  | .work _ => True

def peerStep (balance : Nat) : Event → Nat
  | .work elapsed => balance - elapsed
  | .retry _ _ _ => balance

-- Any number of premature retries leave the frame stopped and give
-- exactly the same peer balance as evaluating the worker turns alone.
theorem stopped (deadline allowance : Nat) (events : List Event)
    (h : ∀ e ∈ events, before deadline e) (cursor peer : Nat) :
    events.foldl (step deadline allowance) ⟨0, cursor, peer⟩ =
      ⟨0, cursor, events.foldl peerStep peer⟩ := by
  induction events generalizing peer with
  | nil => rfl
  | cons e tail ih =>
    have rest := fun t ht => h t (List.mem_cons_of_mem e ht)
    have early := h e (List.mem_cons_self)
    cases e with
    | work elapsed => exact ih rest (peer - elapsed)
    | retry now elapsed advance =>
      change now < deadline at early
      have unchanged : step deadline allowance ⟨0, cursor, peer⟩
          (.retry now elapsed advance) = ⟨0, cursor, peer⟩ := by
        rw [step, eligible, if_pos early]
        rfl
      rw [List.foldl_cons, unchanged]
      exact ih rest peer

-- A late sample gets one allowance even if many windows were missed.
theorem oneWindow (deadline now allowance : Nat) (s : State)
    (h : deadline ≤ now) : eligible deadline now allowance s = allowance :=
  if_neg (Nat.not_lt.mpr h)

#print axioms stopped
#print axioms oneWindow
end Keel.Service
