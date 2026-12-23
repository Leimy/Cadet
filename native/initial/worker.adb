with Grants; use Grants;
with Actors; use Actors;
function Worker (Arg, Mask, Spare, Budget, Hz : Word) return Word
  with SPARK_Mode, Side_Effects
is
   use type Word;
   Before : constant Word := Marker;
begin
   if Before /= Initial or Mask /= 0 or Spare /= 0 or Budget = 0 or Hz = 0 then
      return 0;
   end if;
   if Arg = 0 then
      loop Marker := Arg; end loop; -- test preemption during active work
   end if;
   Marker := Arg * 7;
   Yield;
   declare
      Answer : constant Word := Marker;
   begin
      return Answer;
   end;
end Worker;
