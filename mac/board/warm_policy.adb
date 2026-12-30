function Warm_Policy (Good, Candidate, Prior_Error, Failure, Epoch : Word)
  return Word with SPARK_Mode is
begin
   if Good not in 1 .. 4 or Candidate not in 1 .. 4 or Epoch >= 16383
     or Prior_Error > 2 or Failure > 2
     or (Prior_Error /= 0 and Candidate /= Good)
   then
      return 0;
   elsif Failure = 0 then
      return 256 + Candidate;
   elsif Prior_Error = 0 then
      return Good;
   else
      return 0;
   end if;
end Warm_Policy;
