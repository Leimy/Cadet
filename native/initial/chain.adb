with Grants; use Grants;
with Actors; use Actors;
function Chain (Arg, Mask, Spare, Budget, Hz : Word) return Word
  with SPARK_Mode, Side_Effects
is
   use type Word;
   R : Receipt;
   Result : Word := 1;
   Amount : constant Word := Budget - Budget / 8;
   Before : constant Word := Marker;
begin
   if Before /= Initial or Hz = 0 then return 0; end if;
   Marker := Arg;
   Put ("enter depth="); Put (Arg);
   Put (" rights="); Put (Mask);
   Put (" free="); Put (Spare);
   Put (" ticks="); Put (Budget); Put ((1 => ASCII.LF));
   if Spare > 0 then
      Launch (Construct, Mask, Spare - 1, Amount, Arg + 1, R);
      if (Mask and Construct) = 0 and R.Code = Status'Pos (Denied) then
         Put ("constructor denied" & ASCII.LF);
         return 1;
      end if;
      if R.Code /= Status'Pos (OK) or R.Value = 0 or R.Returned > Amount
        or R.Remaining < R.Returned or R.Remaining - R.Returned > Budget - Amount
      then
         return 0;
      end if;
      Result := R.Value + 1;
      Put ("resume depth="); Put (Arg);
      Put (" child-returned="); Put (R.Returned);
      Put (" balance="); Put (R.Remaining); Put ((1 => ASCII.LF));
   end if;
   declare
      After : constant Word := Marker;
   begin
      if After /= Arg then return 0; end if;
   end;
   if Arg = 0 then
      Put ("instances="); Put (Result); Put ((1 => ASCII.LF));
   end if;
   return Result;
end Chain;
