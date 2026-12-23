with Regions;
with Pages;
package body Machine with SPARK_Mode is
   use type Word;
   type Registers is array (0 .. 30) of Word;
   type Frame is record
      X : Registers;
      SP, PC, PSR : Word;
   end record with Size => 272 * 8;
   type Saved is array (Slot) of Frame with Component_Size => 272 * 8;
   type Tables is array (Slot) of Pages.Tables;
   Map : Tables with Import, Convention => C, External_Name => "initial_tables", Alignment => 4096;
   Frames : Saved := (others => ((others => 0), 0, 0, 0))
     with Export, Convention => C, External_Name => "initial_frames", Alignment => 16;

   type Phase is (Vacant, Ready, Running, Waiting, Finished);
   type Context is record
      State : Phase;
      Id : Word;
      Parent, Caller : Slot; -- ownership and return address are independent
      Rule : Access_Rule;
      Credit : Grant;
      Turn : Ticks;
      Outcome : Status;
      Value : Word;
   end record;
   Unused : constant Context := (Vacant, 0, 0, 0, (0, 0), Empty, 0, OK, 0);
   Pool : array (Slot) of Context := (others => Unused);
   Current : Slot := 0;
   Frequency, Last_Id : Word := 0;
   Last_Image : Regions.Image := 0;

   --  Assembly consumes the selected slot, translation root and deadline.
   type Target is array (0 .. 2) of Word;
   Resume : Target := (others => 0)
     with Export, Convention => C, External_Name => "initial_target";
   procedure Fresh_Memory (Address, Template : Word)
     with Import, Convention => C, External_Name => "fresh_memory",
          Global => null, Always_Terminates;

   procedure Select_Frame is
   begin
      Resume := (Current, Regions.Root (Current) or ((Current + 1) * 2 ** 48),
                 Word'Min (Pool (Current).Credit.Left, Pool (Current).Turn));
   end Select_Frame;

   procedure Reply (Code : Status; Value, Returned : Word := 0) is
   begin
      Frames (Current).X (0) := Status'Pos (Code);
      Frames (Current).X (1) := Value;
      Frames (Current).X (2) := Pool (Current).Credit.Left;
      Frames (Current).X (3) := Returned;
      Select_Frame;
   end Reply;

   procedure Prepare (I : Slot; Program : Regions.Image; Arg : Word; G : Grant) is
   begin
      Regions.Build (Map (I), I, G.Mask, Program);
      Frames (I) := ((Arg, G.Mask, G.Free, G.Left, Frequency, others => 0),
                     Regions.Stack_Top, Regions.Code_Base, 16#340#);
      Pool (I) := (Ready, Last_Id, Current, Current, (Pool (Current).Id, 0),
                   G, 0, OK, 0);
   end Prepare;

   procedure Boot (Hz, Mask, Spare, Milliseconds, Images : Word) is
      Budget : Word;
   begin
      if Hz = 0 or else Milliseconds > Word'Last / Hz then
         Resume := (others => 0);
         return;
      end if;
      Budget := Hz * Milliseconds / 1000;
      if Mask > Rights'Last or Spare > Slot'Last or Images > Regions.Image'Last
        or Budget not in 1 .. Ticks'Last
      then
         Resume := (others => 0);
         return;
      end if;
      Frequency := Hz;
      Current := 0;
      Last_Id := 1;
      Last_Image := Images;
      Prepare (0, 0, 0, (Mask, Spare, Budget));
      Pool (0).State := Running;
      Pool (0).Turn := Budget;
      Select_Frame;
      --  Entry code activates the first root before copying the template.
   end Boot;

   --  No caller can supply a slot or frame address. Identity zero denotes
   --  no grant. Lookup returns the boot slot on a miss, never a child.
   function Find (Id : Word) return Slot is
   begin
      for I in Slot range 1 .. Slot'Last loop
         if Pool (I).Id = Id and Id /= 0 then return I; end if;
      end loop;
      return 0;
   end Find;

   procedure Create (Handle, Mask, Spare, Amount, Arg, Program : Word) is
      Child : Grant;
      Code : Status;
   begin
      if Program > Last_Image then Reply (Denied); return; end if;
      if Last_Id = Word'Last then Reply (No_Space); return; end if;
      for I in Slot range 1 .. Slot'Last loop
         if Pool (I).State = Vacant then
            Split (Pool (Current).Credit, (Handle, Mask, Spare, Amount), Child, Code);
            if Code /= OK then Reply (Code); return; end if;
            Last_Id := Last_Id + 1;
            Fresh_Memory (Regions.Backing (I), Regions.Template (Program));
            Prepare (I, Program, Arg, Child);
            Reply (OK, Last_Id);
            return;
         end if;
      end loop;
      Reply (No_Space);
   end Create;

   procedure Delegate (Id, To : Word) is
      I : constant Slot := Find (Id);
      J : constant Slot := Find (To);
      Code : Status;
   begin
      if I = 0 or I = J or Pool (I).State /= Ready or
        (To /= 0 and (J = 0 or Pool (J).State /= Ready))
      then
         Reply (Denied);
         return;
      end if;
      Assign (Pool (I).Rule, Pool (Current).Id, To, Pool (J).Rule.Owner, Code);
      Reply (Code);
   end Delegate;

   procedure Run (Id, Limit : Word) is
      I : constant Slot := Find (Id);
   begin
      if I = 0 or else not May_Run (Pool (I).Rule, Pool (Current).Id) then
         Reply (Denied);
      elsif Pool (I).State /= Ready then
         Reply (Busy);
      elsif Limit not in 1 .. Ticks'Last then
         Reply (No_Time);
      else
         Pool (Current).State := Waiting;
         Pool (I).Caller := Current;
         Pool (I).State := Running;
         Pool (I).Turn := Limit;
         Current := I;
         Select_Frame;
      end if;
   end Run;

   --  Return a status to the caller. Values and refunds stay with the
   --  target until its owner collects. A yield preserves all registers.
   procedure Stop (Why : Status; Value : Word := 0) is
   begin
      if Current = 0 then
         Resume := (others => 0);
         return;
      end if;
      if Why = Paused then
         Pool (Current).State := Ready;
      else
         Pool (Current).State := Finished;
         Pool (Current).Outcome := Why;
         Pool (Current).Value := Value;
      end if;
      Current := Pool (Current).Caller;
      Pool (Current).State := Running;
      Reply (Why);
   end Stop;

   function Within (I, Ancestor : Slot) return Boolean is
      P : Slot := I;
   begin
      for Step in Slot loop
         if P = Ancestor then return True; end if;
         if P = 0 or Pool (P).State = Vacant then return False; end if;
         P := Pool (P).Parent;
      end loop;
      return False;
   end Within;

   --  A terminated owner can leave reserved descendants behind. Each
   --  context holds only its own residual credit and unused capacity.
   --  Compute the whole refund before clearing any link in the tree.
   procedure Collect (Id : Word) is
      I : constant Slot := Find (Id);
      Account : Grant := Pool (Current).Credit;
      Old : constant Ticks := Account.Left;
      Release : array (Slot) of Boolean := (others => False);
      Child : Grant;
      Outcome : constant Status := Pool (I).Outcome;
      Value : constant Word := Pool (I).Value;
   begin
      if I = 0 or Pool (I).Rule.Owner /= Pool (Current).Id then
         Reply (Denied);
         return;
      elsif Pool (I).State /= Finished then
         Reply (Busy);
         return;
      end if;
      for J in Slot range 1 .. Slot'Last loop
         if Within (J, I) then
            Child := Pool (J).Credit;
            if Pool (J).State not in Ready | Finished
              or Account.Free + Child.Free + 1 > Slot'Last
              or Account.Left + Child.Left > Ticks'Last
            then
               Reply (Busy);
               return;
            end if;
            Release (J) := True;
            Reclaim (Account, Child);
            pragma Assert (Child = Empty);
         end if;
      end loop;
      for J in Slot range 1 .. Slot'Last loop
         if Release (J) then Pool (J) := Unused; end if;
      end loop;
      Pool (Current).Credit := Account;
      Reply (Outcome, Value, Account.Left - Old);
   end Collect;

   procedure Trap (Cause, Elapsed : Word) is
      Caller : constant Slot := Current;
      F : Frame renames Frames (Caller);
      C : Context renames Pool (Caller);
   begin
      Charge (C.Credit, Elapsed);
      C.Turn := C.Turn - Word'Min (Elapsed, C.Turn);
      if C.Credit.Left = 0 then
         Stop (Expired);
      elsif Cause > 6 then
         Stop (Fault);
      elsif C.Turn = 0 then
         --  If the SVC lost the race to the cutoff it had no effect.
         --  Re-execute it on the next turn. An IRQ saved the next PC.
         if Cause /= 0 then F.PC := F.PC - 4; end if;
         Stop (Paused);
      else
         case Cause is
            when 0 => Select_Frame; -- spurious interrupt
            when 1 =>
               Create (F.X (0), F.X (1), F.X (2), F.X (3), F.X (4), F.X (5));
            when 2 => Stop (OK, F.X (0));
            when 3 => Delegate (F.X (0), F.X (1));
            when 4 => Run (F.X (0), F.X (1));
            when 5 => Collect (F.X (0));
            when others => Stop (Paused); -- explicit yield
         end case;
      end if;
   end Trap;
end Machine;
