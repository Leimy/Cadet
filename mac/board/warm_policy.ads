with Pages; use Pages;
-- This board's recovery page is independent of both kernel images.
-- Zero halts. 1..4 retries a slot. 256 + slot accepts the trial.
function Warm_Policy (Good, Candidate, Prior_Error, Failure, Epoch : Word)
  return Word
  with SPARK_Mode, Global => null, Export, Convention => C,
       External_Name => "warm_policy", Linker_Section => ".handoff.policy",
       Post =>
         (if Good not in 1 .. 4 or Candidate not in 1 .. 4
              or Epoch >= 16383 or Prior_Error > 2 or Failure > 2
              or (Prior_Error /= 0 and Candidate /= Good)
          then Warm_Policy'Result = 0
          elsif Failure = 0 then Warm_Policy'Result = 256 + Candidate
          elsif Prior_Error = 0 then Warm_Policy'Result = Good
          else Warm_Policy'Result = 0)
         and (if Failure /= 0 then Warm_Policy'Result in 0 | Good)
         and (if Warm_Policy'Result > 255 then Failure = 0);
