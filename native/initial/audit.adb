with Grants; use Grants;
with Actors; use Actors;
function Audit (Arg, Mask, Spare, Budget, Hz : Word) return Word
  with SPARK_Mode, Side_Effects
is
   use type Word;
   R : Receipt;
   Small : constant Word := Hz / 100;
   Start : constant Word := Marker;

   procedure Fail with Import, Convention => C, External_Name => "__gnat_last_chance_handler",
     No_Return, Global => null;

   procedure Require (Condition : Boolean) is
   begin
      if not Condition then
         if (Mask and Console) /= 0 then Put ("FAIL actor check" & ASCII.LF); end if;
         Fail;
      end if;
   end Require;
begin
   Require (Start = Initial);
   Marker := Arg;
   if Arg = 0 and Mask = Console and Spare = 0 then
      Put ("waiting for initial timer" & ASCII.LF);
      loop null; end loop;
   end if;
   case Arg is
      when 1 =>
         --  A memory grant alone does not confer construction authority.
         Require (Spare = 1 and Mask = Console);
         Launch (Construct, 0, 0, Budget / 2, 0, R);
         Require (R.Code = Status'Pos (Denied));
      when 2 =>
         --  A constructor without the console cannot grant it.
         Require (Mask = Construct and Spare = 1);
         Launch (Construct, Console, 0, Budget / 2, 0, R);
         Require (R.Code = Status'Pos (Denied));
      when 3 =>
         --  The preceding occupant of this slot could print. This one
         --  has no console mapping, so EL1 must return a fault.
         Put ("unexpected console access");
      when 4 =>
         --  Only preemption can return control to our caller.
         loop null; end loop;
      when 5 =>
         Require (Spare = 0);
         Launch (Construct, 0, 0, Budget / 2, 0, R);
         Require (R.Code = Status'Pos (No_Space));
      when 6 =>
         --  Leave a suspended child behind. The owner's collection must
         --  reclaim the whole subtree once, including this untouched grant.
         Create (Construct, 0, 0, Budget / 2, 0, 0, R);
         Require (R.Code = Status'Pos (OK));
      when others =>
         Launch (0, Mask, 0, Small, 1, R);
         Require (R.Code = Status'Pos (Denied));
         Launch (Construct, Word'Last, 0, Small, 1, R);
         Require (R.Code = Status'Pos (Denied));
         Launch (Construct, Mask, Spare, Small, 1, R);
         Require (R.Code = Status'Pos (No_Space));
         Launch (Construct, Mask, 0, 0, 1, R);
         Require (R.Code = Status'Pos (No_Time));
         Launch (Construct, Mask, 0, Word'Last, 1, R);
         Require (R.Code = Status'Pos (No_Time));
         Put ("PASS invalid handle, rights, capacity and budget" & ASCII.LF);
         Launch (Construct, Console, 1, Small, 1, R);
         Require (R.Code = Status'Pos (OK) and R.Value = 1);
         Launch (Construct, Construct, 1, Small, 2, R);
         Require (R.Code = Status'Pos (OK) and R.Value = 2);
         Launch (Construct, Mask, 0, Small, 5, R);
         Require (R.Code = Status'Pos (OK) and R.Value = 5);
         Put ("PASS no amplification or unbacked creation" & ASCII.LF);
         Launch (Construct, 0, 0, Small, 3, R);
         Require (R.Code = Status'Pos (Fault));
         Put ("PASS console withdrawn on slot reuse" & ASCII.LF);
         declare
            Before : constant Word := R.Remaining;
         begin
            Launch (Construct, 0, 0, Small, 4, R);
            Require (R.Code = Status'Pos (Expired) and R.Returned = 0
                     and R.Remaining <= Before and Before - R.Remaining >= Small);
         end;
         Launch (Construct, Mask, 0, Small, 5, R);
         Require (R.Code = Status'Pos (OK) and R.Value = 5);
         Put ("PASS timer stopped child and parent created again" & ASCII.LF);
         Launch (Construct, Construct, 1, Small, 6, R);
         Require (R.Code = Status'Pos (OK) and R.Value = 6
                  and R.Returned in Small / 2 .. Small);
         Create (Construct, 0, 0, Small, 0, 1, R);
         Require (R.Code = Status'Pos (Denied)); -- no additional ELF loaded
         Launch (Construct, Construct, 1, Small, 6, R);
         Require (R.Code = Status'Pos (OK) and R.Value = 6);
         Put ("PASS uncollected subtree reclaimed and absent image denied" & ASCII.LF);
   end case;
   return Arg;
end Audit;
