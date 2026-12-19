import Init

namespace Dma

-- Offsets are whole pages relative to the IOVA window. This abstracts
-- descriptor decoding and hardware translation, using unbounded numbers.
def translate (base count offset : Nat) : Option Nat :=
  if offset < count then some (base + offset) else none

def Inside (base count page : Nat) : Prop :=
  base ≤ page ∧ page < base + count

theorem mapped_inside {base count offset page : Nat}
    (h : translate base count offset = some page) : Inside base count page := by
  unfold translate at h
  split at h
  · rename_i valid
    cases h
    exact ⟨Nat.le_add_right base offset, Nat.add_lt_add_left valid base⟩
  · cases h

-- A translated request may survive CPU revocation. An arbitrary number
-- of requests can be outstanding and they may finish in any order.
inductive Phase where
  | cold | live | retired

inductive Reach (base count : Nat) : Phase → Bool → List Nat → Prop where
  | init : Reach base count .cold true []
  | bind : Reach base count .cold true [] → Reach base count .live true []
  | issue {pages offset page pin} :
      Reach base count .live pin pages →
      translate base count offset = some page →
      Reach base count .live pin (page :: pages)
  | revoke {pages pin} :
      Reach base count .live pin pages → Reach base count .retired pin pages
  -- Allow any subset to remain, including the empty batch.
  | complete {phase pin pages rest} :
      Reach base count phase pin pages → (∀ page ∈ rest, page ∈ pages) →
      Reach base count phase pin rest

theorem outstanding_confined {base count pin pages phase}
    (r : Reach base count phase pin pages) :
    pin = true ∧ ∀ page ∈ pages, Inside base count page := by
  induction r with
  | init => exact ⟨rfl, fun _ h => nomatch h⟩
  | bind _ ih => exact ih
  | issue _ tr ih =>
    refine ⟨ih.1, ?_⟩
    intro page member
    cases member with
    | head => exact mapped_inside tr
    | tail _ h => exact ih.2 page h
  | revoke _ ih => exact ih
  | complete _ subset ih =>
    exact ⟨ih.1, fun page h => ih.2 page (subset page h)⟩

#print axioms mapped_inside
#print axioms outstanding_confined
end Dma
