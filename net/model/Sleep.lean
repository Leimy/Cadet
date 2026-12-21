import Init

namespace Keel.Sleep

-- For one interface subgrant and its independent application grant.
-- Times are actual execution ticks, except for idle wall time.
inductive Turn where
  | idle (elapsed : Nat)
  | interface (ticks : Nat)
  | application (ticks : Nat)

def settle (link app : Nat) : List Turn → Nat × Nat
  | [] => (link, app)
  | .idle _ :: xs => settle link app xs
  | .interface t :: xs => settle (link - t) app xs
  | .application t :: xs => settle link (app - t) xs

def running : List Turn → List Turn
  | [] => []
  | .idle _ :: xs => running xs
  | x :: xs => x :: running xs

-- Removing every idle interval preserves both balances for any trace.
theorem noIdleCharge (link app : Nat) (xs : List Turn) :
    settle link app xs = settle link app (running xs) := by
  induction xs generalizing link app with
  | nil => rfl
  | cons x xs ih =>
    cases x with
    | idle => exact ih link app
    | interface t => exact ih (link - t) app
    | application t => exact ih link (app - t)

def accepted : List Turn → Nat
  | [] => 0
  | .application t :: xs => t + accepted xs
  | _ :: xs => accepted xs

private theorem debit (a b c : Nat) : a - b - c = a - (b + c) := by
  induction c with
  | zero => rfl
  | succ c ih =>
    exact (Nat.sub_succ (a-b) c).trans ((congrArg Nat.pred ih).trans (Nat.sub_succ a (b+c)).symm)

-- Even exhausted interface grants cannot borrow from the application.
-- Assumes only bound requests can cause application dispatch.
theorem separatePayer (link app : Nat) (xs : List Turn) :
    (settle link app xs).2 = app - accepted xs := by
  induction xs generalizing link app with
  | nil => rfl
  | cons x xs ih =>
    cases x with
    | idle => exact ih link app
    | interface t => exact ih (link - t) app
    | application t =>
      exact (ih link (app - t)).trans (debit app t (accepted xs))

#print axioms noIdleCharge
#print axioms separatePayer
end Keel.Sleep
