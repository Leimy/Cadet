import Init
namespace Tickets

structure Attempt where
  revision : Nat
  worker : Nat

inductive Ticket where
  | held (current : Attempt)
  | done (winner : Attempt) (result : Nat)

-- Authorization for a fresh publication, excluding read-only receipts.
def mayFinish (ticket : Ticket) (request : Attempt) : Prop :=
  match ticket with
  | .held current => current.revision = request.revision ∧ current.worker = request.worker
  | .done _ _ => False

-- tip.rev is assigned from the Station head + 1. Later handoffs can
-- return to the very same worker, but cannot revive its old revision.
theorem fenced (old : Attempt) (head later worker : Nat)
    (seen : old.revision ≤ head) (advanced : head + 1 ≤ later) :
    ¬ mayFinish (.held ⟨later, worker⟩) old := by
  intro ok
  exact Nat.ne_of_lt (Nat.lt_of_le_of_lt seen advanced) ok.1.symm

theorem wrongWorker (current other : Attempt)
    (different : current.worker ≠ other.worker) :
    ¬ mayFinish (.held current) other :=
  fun ok => different ok.2

theorem terminal (winner request : Attempt) (result : Nat) :
    ¬ mayFinish (.done winner result) request :=
  fun impossible => impossible

-- A delayed completion packet contains one proposal for each distinct
-- key. Every row still carries its original attempt, even after handoff.
def noFreshWrites : List (Ticket × Attempt) → Prop
  | [] => True
  | (row, old) :: tail => ¬ mayFinish row old ∧ noFreshWrites tail

def displaced (row : Ticket × Attempt) : Prop :=
  match row.1 with
  | .held current => row.2.revision < current.revision
  | .done _ _ => True

theorem delayedBatch (rows : List (Ticket × Attempt))
    (obsolete : ∀ pair ∈ rows, displaced pair) : noFreshWrites rows := by
  induction rows with
  | nil => exact True.intro
  | cons pair rest ih =>
    obtain ⟨row, old⟩ := pair
    have gone := obsolete (row, old) List.mem_cons_self
    constructor
    · cases row with
      | done winner value => exact terminal winner old value
      | held current => exact fun ok => Nat.ne_of_lt gone ok.1.symm
    · exact ih (fun pair h => obsolete pair (List.mem_cons_of_mem _ h))

-- A projection is a partial map of accepted tile values. Once the
-- per-ticket guards succeed, disjoint projections give the same pixels
-- in either gather order. This makes no claim about log revision order.
def gather (parent : Nat → Nat) (patch : Nat → Option Nat) (key : Nat) : Nat :=
  (patch key).getD (parent key)

theorem disjointGather (parent : Nat → Nat) (a b : Nat → Option Nat)
    (disjoint : ∀ k, a k = none ∨ b k = none) (key : Nat) :
    gather (gather parent a) b key = gather (gather parent b) a key := by
  unfold gather
  cases disjoint key with
  | inl absent => rw [absent]; rfl
  | inr absent => rw [absent]; rfl

-- The transport authenticates an identity and a session. Neither
-- substitutes for checking the original reservation in the parent.
structure Channel where
  station : Nat
  session : Nat

def mayPublish (pin record : Channel) (ticket : Ticket) (request : Attempt) : Prop :=
  pin.station = record.station ∧ pin.session = record.session ∧ mayFinish ticket request

theorem freshSession (station old fresh : Nat) (changed : old ≠ fresh)
    (ticket : Ticket) (request : Attempt) :
    ¬ mayPublish ⟨station, fresh⟩ ⟨station, old⟩ ticket request :=
  fun ok => changed ok.2.1.symm

theorem authenticatedButFenced (pin record : Channel) (old : Attempt)
    (head later worker : Nat) (seen : old.revision ≤ head) (advanced : head + 1 ≤ later) :
    ¬ mayPublish pin record (.held ⟨later, worker⟩) old :=
  fun ok => fenced old head later worker seen advanced ok.2.2

#print axioms freshSession
#print axioms authenticatedButFenced
#print axioms disjointGather
#print axioms delayedBatch
#print axioms fenced
#print axioms wrongWorker
#print axioms terminal
-- For an already published identity, mounting cannot mint a new name.
-- Authentication and the devices are abstract inputs.
def reopen (sealedId : Option Nat) (unlocked valid : Bool) : Option Nat :=
  if unlocked && valid then sealedId else none

theorem sameIdentity (sealedId : Option Nat) (unlocked valid : Bool) (id : Nat)
    (mounted : reopen sealedId unlocked valid = some id) :
    sealedId = some id ∧ unlocked = true ∧ valid = true := by
  cases unlocked <;> cases valid <;> simp_all [reopen]

#print axioms sameIdentity
end Tickets
