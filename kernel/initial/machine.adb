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
   subtype CPU is Word range 0 .. 35;
   Here, Last_CPU : CPU := 0;
   Service_Grant, Awaiting : Boolean := False;
   --  Optional periodic grant supplied by the board. No maintenance tick.
   Allowance : Ticks := 0;
   Period, Window_End : Word := 0;
   Alarm : Word := 0 with Export, Convention => C, External_Name => "initial_alarm";
   type Port_Set is array (0 .. 7) of Word;
   type Extra is record
      Detached, Installed, Started, Asleep, Pending : Boolean;
      ASID : Word;
      Links : Port_Set;
   end record;
   Clear : constant Extra := (False, False, False, False, False, 0, (others => 0));
   More : array (Slot) of Extra := (others => Clear);
   Targets : array (CPU) of Target := (others => (others => 0))
     with Export, Convention => C, External_Name => "initial_target";
   procedure Fresh_Memory (Address, Template : Word)
     with Import, Convention => C, External_Name => "fresh_memory",
          Global => null, Always_Terminates;

   procedure Wake (Index : CPU)
     with Import, Convention => C, External_Name => "wake_core",
          Global => null, Always_Terminates;
   procedure Seal_Image (Code, Data : Word)
     with Import, Convention => C, External_Name => "seal_image",
          Global => null, Always_Terminates;

   procedure Choose (Index : CPU; I : Slot)
     with Post =>
       Targets (Index) (0) = I
       and Targets (Index) (2) = Word'Min (Pool (I).Credit.Left, Pool (I).Turn)
       and (for all C in CPU => (if C /= Index then Targets (C) = Targets'Old (C)))
   is
      Tag : constant Word := (if More (I).Installed then More (I).ASID else I + 1);
   begin
      Targets (Index) := (I, Regions.Root (I) or (Tag * 2 ** 48),
                          Word'Min (Pool (I).Credit.Left, Pool (I).Turn));
   end Choose;

   procedure Select_Frame
     with Post => (for all C in CPU => (if C /= Here then Targets (C) = Targets'Old (C)))
   is
   begin
      Choose (Here, Current);
   end Select_Frame;

   procedure Reply (Code : Status; Value, Returned : Word := 0)
     with Post => Frames (Current).X (0) = Status'Pos (Code)
       and (for all C in CPU => (if C /= Here then Targets (C) = Targets'Old (C)))
   is
   begin
      Frames (Current).X (0) := Status'Pos (Code);
      Frames (Current).X (1) := Value;
      Frames (Current).X (2) := Pool (Current).Credit.Left;
      Frames (Current).X (3) := Returned;
      Select_Frame;
   end Reply;

   procedure Prepare (I : Slot; Program : Regions.Image; Arg : Word; G : Grant) is
   begin
      More (I) := Clear;
      Regions.Build (Map (I), I, G.Mask, Program);
      Frames (I) := ((Arg, G.Mask, G.Free, G.Left, Frequency, others => 0),
                     Regions.Stack_Top, Regions.Code_Base, 16#340#);
      Pool (I) := (Ready, Last_Id, Current, Current, (Pool (Current).Id, 0),
                   G, 0, OK, 0);
   end Prepare;

   procedure Boot (Hz, Mask, Spare, Milliseconds, Images, Endowment, CPUs, Period_MS : Word) is
      Budget : Word;
   begin
      if CPUs not in 1 .. CPU'Last + 1 or else Endowment > 1
        or else (Endowment = 1 and then Mask /= Construct + Console)
        or else Hz = 0 or else Milliseconds > Word'Last / Hz
        or else Period_MS > Word'Last / Hz
        or else (Period_MS /= 0 and (Endowment = 0 or Milliseconds > Period_MS))
      then
         Targets (Here) := (others => 0);
         return;
      end if;
      Budget := Hz * Milliseconds / 1000;
      if Mask > Rights'Last or Spare > Slot'Last or Images > Regions.Image'Last
        or Budget not in 1 .. Ticks'Last
      then
         Targets (Here) := (others => 0);
         return;
      end if;
      Allowance := Budget;
      Period := Hz * Period_MS / 1000;
      Frequency := Hz;
      Last_CPU := CPUs - 1;
      Service_Grant := Endowment = 1;
      Current := 0;
      Last_Id := 1;
      Last_Image := Images;
      Prepare (0, 0, 0, (Mask, Spare, Budget));
      Frames (0).X (5) := CPUs;
      if Service_Grant then
         Regions.Endow (Map (0));
      end if;
      Pool (0).State := Running;
      Pool (0).Turn := Budget;
      Select_Frame;
      --  Entry code activates the first root before copying the template.
   end Boot;

   --  No caller can supply a slot or frame address. Identity zero denotes
   --  no grant. Lookup returns the boot slot on a miss, never a child.
   function Find (Id : Word) return Slot
     with Post => (if Find'Result /= 0 then Id /= 0 and Pool (Find'Result).Id = Id)
   is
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
      elsif More (I).Installed or Pool (I).State /= Ready then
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
   procedure Stop (Why : Status; Value : Word := 0)
     with Post =>
       (if Current'Old /= 0 and More'Old (Current'Old).Detached then
           Current = Current'Old and not More (Current).Detached
           and Pool (Current).State = (if Why = Paused then Ready else Finished)
           and Targets (Here) = (0, 0, 0)
           and (for all C in CPU => (if C /= Here then Targets (C) = Targets'Old (C)))
           and (for all I in Slot => (if I /= Current then Pool (I) = Pool'Old (I))))
   is
   begin
      if Current = 0 then
         Targets (Here) := (others => 0);
         return;
      end if;
      if Why = Paused then
         Pool (Current).State := Ready;
      else
         Pool (Current).State := Finished;
         Pool (Current).Outcome := Why;
         Pool (Current).Value := Value;
      end if;
      if More (Current).Detached then
         More (Current).Detached := False;
         Targets (Here) := (others => 0);
         if Awaiting then
            Awaiting := False;
            Wake (0);
         end if;
         return;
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
      elsif More (I).Installed or Pool (I).State /= Finished then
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
         if Release (J) then
            Pool (J) := Unused;
            More (J) := Clear;
         end if;
      end loop;
      Pool (Current).Credit := Account;
      Reply (Outcome, Value, Account.Left - Old);
   end Collect;

   --  The owner selects a PE. A remote turn leaves the caller runnable.
   --  Publication and the Ready -> Running transition share the trap lock.
   --  The caller's own resume record is refreshed on every reply.
   --  Only a successful claim may change another CPU's assignment.
   procedure Send (Id, Index, Limit : Word)
     with Post =>
       (for all C in CPU =>
          (if C /= Here and (C /= Index or Frames (Current).X (0) /= Status'Pos (OK))
           then Targets (C) = Targets'Old (C)))
       and then
         (if Frames (Current).X (0) = Status'Pos (OK) then
             Here = 0 and then Index in 1 .. Last_CPU
             and then Targets'Old (Index) (2) = 0
             and then Targets (Index) (0) in 1 .. Slot'Last
             and then Targets (Index) (2) in 1 .. Limit
             and then (for all I in Slot =>
               (if I = Targets (Index) (0) then
                   Pool'Old (I).Id = Id and Pool'Old (I).State = Ready
                   and May_Run (Pool'Old (I).Rule, Pool'Old (Current).Id)
                   and Pool (I).State = Running and More (I).Detached
                   and Targets (Index) (2) <= Pool'Old (I).Credit.Left
                else Pool (I) = Pool'Old (I)))
          else Pool = Pool'Old)
   is
      I : constant Slot := Find (Id);
   begin
      if I = 0 or Index not in 1 .. Last_CPU or Here /= 0
        or not May_Run (Pool (I).Rule, Pool (Current).Id)
      then
         Reply (Denied);
      elsif Targets (Index) (2) /= 0 or Pool (I).State /= Ready or More (I).Asleep then
         Reply (Busy);
      elsif Limit not in 1 .. Ticks'Last or Pool (I).Credit.Left = 0 then
         Reply (No_Time);
      else
         More (I).Detached := True;
         More (I).Started := True;
         Pool (I).State := Running;
         Pool (I).Turn := Limit;
         Choose (Index, I);
         Wake (Index);
         Reply (OK);
      end if;
   end Send;

   --  The constructor has already decoded the executable in user space.
   --  A new suspended image owns neither a device nor any CPU time.
   procedure Install (PC, Tag : Word) is
   begin
      if PC not in Regions.Code_Base .. Regions.Code_Base + 32767
        or PC mod 4 /= 0 or Tag not in 16 .. 255
      then Reply (Denied); return; end if;
      if Last_Id = Word'Last or Pool (Current).Credit.Free = 0 then
         Reply (No_Space); return;
      end if;
      for M of More loop
         if M.ASID = Tag then Reply (Busy); return; end if;
      end loop;
      for I in Slot range 1 .. Slot'Last loop
         if Pool (I).State = Vacant then
            Pool (Current).Credit.Free := Pool (Current).Credit.Free - 1;
            Last_Id := Last_Id + 1;
            Prepare (I, 0, 0, Empty);
            Seal_Image (Regions.Image_Base (I), Regions.Backing (I));
            Regions.Install (Map (I), I);
            Frames (I).PC := PC;
            Frames (I).X (0) := Regions.Stack_Base;
            More (I).Installed := True;
            More (I).ASID := Tag;
            Reply (OK, Last_Id);
            return;
         end if;
      end loop;
      Reply (No_Space);
   end Install;

   --  Only the explicitly endowed principal can issue external grants,
   --  map its own frame pool, or connect its children. No actor names,
   --  device protocols, account identities or scheduler queues live here.
   procedure Control (Op, Id, A, B, D : Word) is
      I : constant Slot := Find (Id);
      J : Pages.Slot;
   begin
      if Current /= 0 or not Service_Grant then
         Reply (Denied);
      elsif Op = 8 then
         Install (Id, A);
      elsif Op = 14 then
         --  Test and arm under the same lock as remote completion.
         --  A peripheral wait is also allowed with no active child.
         Awaiting := (for some K in CPU range 1 .. Last_CPU => Targets (K) (2) /= 0);
         Reply (OK, Boolean'Pos (Awaiting));
         if Awaiting or Id = 1 then
            Targets (Here) (2) := Targets (Here) (2) or 2 ** 63;
         end if;
      elsif I = 0 or not More (I).Installed or Pool (I).Rule.Owner /= Pool (Current).Id then
         Reply (Denied);
      elsif Op = 9 and not More (I).Started and A in Regions.Page_Number
        and B in 16#4000_0000# .. 16#401F_FFFF# and B mod 4096 = 0 and D <= 1
      then
         J := Regions.Leaf_At (B);
         if Map (I) (J) /= 0 then Reply (Denied); return; end if;
         Map (I) (J) := Regions.Shared_Leaf (A, D = 1);
         Reply (OK);
      elsif Op = 10 and A < 8 and More (Find (B)).Installed and Id /= B then
         More (I).Links (Natural (A)) := B;
         Reply (OK);
      elsif Op = 11 and A in 1 .. Ticks'Last and Pool (I).State = Ready
        and Pool (I).Credit.Left = 0
      then
         Pool (I).Credit.Left := A;
         Reply (OK);
      elsif Op = 12 then
         Reply (OK, (if Pool (I).State = Finished then 4
                     elsif Pool (I).State = Running then 0
                     elsif Pool (I).Credit.Left = 0 then 3
                     elsif More (I).Asleep then 2 else 1), More (I).ASID);
         Frames (Current).X (2) := Pool (I).Credit.Left;
      elsif Op = 13 and Pool (I).State in Ready | Finished
        and Pool (Current).Credit.Free < Slot'Last
      then
         Reply (OK, Pool (I).Credit.Left, More (I).ASID);
         Pool (Current).Credit.Free := Pool (Current).Credit.Free + 1;
         Pool (I) := Unused;
         More (I) := Clear;
      elsif Op = 17 then
         More (I).Asleep := False;
         More (I).Pending := True;
         Reply (OK);
      else
         Reply (Denied);
      end if;
   end Control;

   procedure Notify (Port : Word) is
      I : Slot;
   begin
      if Port < 8 then
         I := Find (More (Current).Links (Natural (Port)));
         if I /= 0 then
            More (I).Pending := not More (I).Asleep;
            More (I).Asleep := False;
         end if;
      end if;
      Select_Frame;
   end Notify;

   procedure Trap (Cause, Elapsed, Processor, Now : Word) is
   begin
      if Processor not in CPU or else Targets (Processor) (0) not in Slot then return; end if;
      Here := Processor;
      Current := Targets (Here) (0);
      declare
         Caller : constant Slot := Current;
         F : Frame renames Frames (Caller);
         C : Context renames Pool (Caller);
         Bill : Word := Elapsed;
      begin
         if Caller = 0 and Period > 0 then
            if Window_End = 0 then Window_End := Now - Elapsed + Period; end if;
            if Now >= Window_End then
               --  Retain only the present window, even after a long sleep.
               Bill := Word'Min (Elapsed, (Now - Window_End) mod Period);
               Window_End := Now - (Now - Window_End) mod Period + Period;
               C.Credit.Left := Allowance;
               C.Turn := Allowance;
            end if;
         end if;
         Charge (C.Credit, Bill);
         C.Turn := C.Turn - Word'Min (Bill, C.Turn);
         if Caller = 0 and Period > 0 and C.Credit.Left = 0 and Cause <= 17 then
            --  Arm exactly one deadline, only when throttled. The next
            --  grant is inaccessible until the architecture wait completes.
            if Cause /= 0 then F.PC := F.PC - 4; end if;
            Alarm := Window_End;
            Window_End := Window_End + Period;
            C.Credit.Left := Allowance;
            C.Turn := Allowance;
            Select_Frame;
            Targets (0) (2) := Targets (0) (2) or 2 ** 62;
         elsif C.Credit.Left = 0 and not More (Caller).Installed then
            Stop (Expired);
         elsif Cause > 17 then
            Stop (Fault);
         elsif C.Turn = 0 or C.Credit.Left = 0 then
            --  A trapped call lost to the cutoff. Retry it on renewal.
            if Cause /= 0 then F.PC := F.PC - 4; end if;
            Stop (Paused);
         else
            case Cause is
               when 0 => Select_Frame;
               when 1 => Create (F.X (0), F.X (1), F.X (2), F.X (3), F.X (4), F.X (5));
               when 2 => Stop (OK, F.X (0));
               when 3 => Delegate (F.X (0), F.X (1));
               when 4 => Run (F.X (0), F.X (1));
               when 5 => Collect (F.X (0));
               when 6 => Stop (Paused);
               when 7 => Send (F.X (0), F.X (1), F.X (2));
               when 15 =>
                  if More (Caller).Pending then
                     More (Caller).Pending := False;
                     Select_Frame;
                  elsif More (Caller).Installed then
                     More (Caller).Asleep := True;
                     Stop (Paused);
                  else
                     Reply (Denied);
                  end if;
               when 16 => Notify (F.X (0));
               when others => Control (Cause, F.X (0), F.X (1), F.X (2), F.X (3));
            end case;
         end if;
      end;
   end Trap;
end Machine;
