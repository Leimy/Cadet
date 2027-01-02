import Init

namespace Keel.Handoff

variable {Image : Type}

-- A request carries the boot number on which it was issued. Init
-- has reset its device, and the trampoline waits for every secondary.
structure State (I : Type) where
  good : I
  epoch : Nat

inductive Outcome (I : Type) where
  | tryOnce (image : I)
  | start (s : State I)
  | halt

def decide (s : State Image) (candidate : Image) (retry healthy : Bool) :
    Outcome Image :=
  if healthy then .start ⟨candidate, s.epoch + 1⟩
  else if retry then .halt else .tryOnce s.good

theorem firstFailure (s : State Image) (candidate : Image) :
    decide s candidate false false = .tryOnce s.good := rfl

theorem recoveryFailure (s : State Image) :
    decide s s.good true false = .halt := rfl

-- Only a successful probe can produce a new live state. Recovery
-- always probes the saved image, regardless of the failed candidate.
inductive LiveStep (s : State Image) : State Image → Prop where
  | accepted (candidate : Image) :
      LiveStep s ⟨candidate, s.epoch + 1⟩
  | recovered (failed : Image) (retry : decide s failed false false = .tryOnce s.good) :
      LiveStep s ⟨s.good, s.epoch + 1⟩

inductive Later (s : State Image) : State Image → Prop where
  | one {t} (step : LiveStep s t) : Later s t
  | more {t u} (previous : Later s t) (step : LiveStep t u) : Later s u

theorem noReplay {s t : State Image} (history : Later s t) :
    s.epoch < t.epoch := by
  induction history with
  | one step => cases step <;> exact Nat.lt_succ_self _
  | more _ step ih => cases step <;> exact Nat.lt.step ih

-- In the desktop handoff both banks hold images. Writing the inactive
-- bank cannot change the snapshot used by the watchdog on a failed trial.
def stage (banks : Bool → Image) (good : Bool) (candidate : Image) : Bool → Image :=
  fun bank => if bank == !good then candidate else banks bank

theorem keepsGood (banks : Bool → Image) (good : Bool) (candidate : Image) :
    stage banks good candidate good = banks good := by
  cases good <;> rfl

theorem stagesCandidate (banks : Bool → Image) (good : Bool) (candidate : Image) :
    stage banks good candidate (!good) = candidate := by
  cases good <;> rfl

#print axioms keepsGood
#print axioms stagesCandidate
#print axioms firstFailure
#print axioms recoveryFailure
#print axioms noReplay
end Keel.Handoff
