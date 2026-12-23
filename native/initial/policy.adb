with Grants; use Grants;
with Actors; use Actors;
function Policy (Arg, Mask, Spare, Budget, Hz : Word) return Word
  with SPARK_Mode, Side_Effects
is
   use type Word;
   Target : constant Word := Arg / 16;
   Mode : constant Word := Arg mod 16;
   R : Receipt;
   procedure Read_Test with Import, Convention => C, External_Name => "read_test",
     Global => (In_Out => Kernel), Always_Terminates;
   procedure Write_Test with Import, Convention => C, External_Name => "write_test",
     Global => (In_Out => Kernel), Always_Terminates;

   --  Only a disposition and our own balance come back from Run.
   function Seen (Code : Status) return Boolean is
     (R.Code = Status'Pos (Code) and R.Value = 0 and R.Returned = 0
      and R.Remaining <= Budget);
begin
   if Mask /= 0 or Spare /= 0 or Hz = 0 then return 0; end if;
   Marker := Target;
   case Mode is
      when 0 =>
         --  Holding the selector before delegation confers no authority.
         Run (Target, Hz / 100, R);
         if not Seen (Denied) then return 0; end if;
         Yield;
         --  Running a sibling never conveys its owner's rights.
         Collect (Target, R);
         if not Seen (Denied) then return 0; end if;
         Delegate (Target, 0, R);
         if not Seen (Denied) then return 0; end if;
         Create (Construct, 0, 0, 1, 0, 0, R);
         if not Seen (Denied) then return 0; end if;
         Run (Target, Hz / 100, R);
         if not Seen (Paused) then return 0; end if;
         Yield;
         --  The owner has withdrawn the right between turns.
         Run (Target, Hz / 100, R);
         if not Seen (Denied) then return 0; end if;
         Yield;
         Run (Target, Hz / 100, R);
         if not Seen (OK) then return 0; end if;
         Collect (Target, R);
         if not Seen (Denied) then return 0; end if;
         declare
            After : constant Word := Marker;
         begin
            if After /= Target then return 0; end if;
         end;
         return 2;
      when 1 =>
         Run (Target, Hz / 100, R);
         if not Seen (Paused) then return 0; end if;
         Read_Test;
      when 2 =>
         --  Reusing a departed actor's slot must not inherit its permission.
         Run (Target, Hz / 100, R);
         if not Seen (Denied) then return 0; end if;
         Yield;
         Write_Test;
      when 3 =>
         --  This target never yields. Choose a 1 ms turn, then let it use
         --  the rest of its own grant. Both cutoffs are enforced by EL1.
         Run (Target, Hz / 1000, R);
         if not Seen (Paused) then return 0; end if;
         Run (Target, Ticks'Last, R);
         if not Seen (Expired) then return 0; end if;
         return 2;
      when others => null;
   end case;
   return 0;
end Policy;
