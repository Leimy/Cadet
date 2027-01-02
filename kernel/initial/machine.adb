with Regions;
with Pages;
package body Machine with SPARK_Mode is
   use type Word;
   use type Pages.Tables;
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
   Unused : constant Context := (Vacant, 0, 0, 0, (0, Nobody), Empty, 0, OK, 0);
   Pool : array (Slot) of Context := (others => Unused);
   Current : Slot := 0;
   Frequency, Last_Id : Word := 0;
   Last_Image : Regions.Image := 0;

   --  Assembly consumes the selected slot, translation root and deadline.
   type Target is array (0 .. 2) of Word;
   subtype CPU is Word range 0 .. 35;
   Here, Last_CPU : CPU := 0;
   Service_Grant : Boolean := False;
   Issuer : Slot := 0;
   Board_Grant : Boolean := False;
   Primary_Grant : Boolean := False;
   --  Opt-in VZ endowment. One boot-pinned pair, no allocator or queue.
   Last_Trap : Word := 23;
   Left_Id, Right_Id, Revision : Word := 0;
   Frozen : Boolean := False;
   type Cell is record
      Full : Boolean;
      Value : Word;
   end record;
   Inbox : array (Boolean) of Cell := (others => (False, 0));
   Bound : Word := 0;
   Pinned : array (Regions.Extension) of Word := (others => 0);
   type Bits is mod 2 ** 32;
   Enable_Line : Bits with Volatile, Import, External_Name => "device_enable",
     Async_Readers, Effective_Writes;
   Events : Word with Volatile, Import, External_Name => "device_events", Async_Writers;
   Alarm : array (CPU) of Word := (others => 0)
     with Export, Convention => C, External_Name => "initial_alarm";
   type Port_Set is array (0 .. 7) of Word;
   subtype Assigned_Tag is Word range 0 .. 127
     with Static_Predicate => Assigned_Tag in 0 | 16 .. 127;
   subtype Tag is Word range 16 .. 175;
   function Effective (I : Slot; Assigned : Assigned_Tag) return Tag is
     (if Assigned = 0 then 128 + I else Assigned)
     with Post => (if Assigned = 0 then Effective'Result = 128 + I
                   else Effective'Result = Assigned and Effective'Result < 128);

   type Extra is record
      Detached, Installed, Started, Asleep, Pending : Boolean;
      ASID : Assigned_Tag;
      Core : CPU;
      Funding : Window;
      Links : Port_Set;
      Initial_Arg : Word;
      Program : Regions.Image;
   end record;
   Clear : constant Extra := (False, False, False, False, False, 0, 0, Once, (others => 0), 0, 0);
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

   --  Synchronous inner-shareable TLBI. Its architectural effect is
   --  the trusted transition in Translation.lean. No caller supplies a root.
   procedure Invalidate (ASID : Tag)
     with Import, Convention => C, External_Name => "invalidate_asid",
          Global => null, Always_Terminates;

   --  Under the trap lock, after the last CPU switched away from I.
   --  Disconnect the only valid L1 entry before recycling either the
   --  table or the tag. Use the old tag even if the next slot differs.
   procedure Retire (I : Slot)
     with Pre => I /= 0 and Pool (I).State in Ready | Finished,
          Post => Map (I) (1) = 0 and More (I) = More'Old (I)
   is
   begin
      Map (I) (1) := 0;
      Invalidate (Effective (I, More (I).ASID));
   end Retire;

   procedure Choose (Index : CPU; I : Slot)
     with Post =>
       Targets (Index) (0) = I
       and Targets (Index) (1) / 2 ** 48 = Effective (I, More (I).ASID)
       and Targets (Index) (2) = Word'Min (Pool (I).Credit.Left, Pool (I).Turn)
       and (for all C in CPU => (if C /= Index then Targets (C) = Targets'Old (C)))
   is
      ASID : constant Tag := Effective (I, More (I).ASID);
   begin
      Targets (Index) := (I, Regions.Root (I) or (ASID * 2 ** 48),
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

   procedure Prepare (I : Slot; Program : Regions.Image; Arg : Word; G : Grant)
     with Post => Pool (I).State = Ready and Pool (I).Id = Last_Id
       and Pool (I).Credit = G and Pool (I).Rule = (Pool'Old (Current).Id, Nobody)
       and not More (I).Started and More (I).Links = Port_Set'(others => 0)
       and More (I).Program = Program and More (I).Initial_Arg = Arg
       and (for all J in Slot => (if J /= I then Pool (J) = Pool'Old (J)))
   is
   begin
      More (I) := Clear;
      More (I).Initial_Arg := Arg;
      More (I).Program := Program;
      Regions.Build (Map (I), I, G.Mask, Program);
      Frames (I) := ((Arg, G.Mask, G.Free, G.Left, Frequency, Last_CPU + 1, others => 0),
                     Regions.Stack_Top, Regions.Code_Base, 16#340#);
      Pool (I) := (Ready, Last_Id, Current, Current, (Pool (Current).Id, Nobody),
                   G, 0, OK, 0);
   end Prepare;

   procedure Boot (Hz, Mask, Spare, Milliseconds, Images, Endowment, CPUs, Period_MS : Word) is
      Budget : Word;
   begin
      if CPUs not in 1 .. CPU'Last + 1 or else (Endowment not in 0 | 1 | 3 and then not (Regions.Apple and Endowment in 7 | 11))
        or else (Endowment /= 0 and then Mask /= Construct + Console)
        or else (Endowment in 3 | 7 | 11 and then (Images /= 0 or Period_MS = 0))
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
      Frequency := Hz;
      Last_CPU := CPUs - 1;
      Service_Grant := Endowment /= 0;
      Board_Grant := Endowment in 3 | 7 | 11;
      Last_Trap := (if Regions.Apple and Endowment = 11 then 28 else 23);
      Primary_Grant := (if Regions.Apple then Endowment = 7 else Board_Grant);
      Current := 0;
      Last_Id := 1;
      Last_Image := Images;
      Prepare (0, 0, 0, (Mask, Spare, Budget));
      More (0).Funding := (Budget, Hz * Period_MS / 1000, 0);
      Frames (0).X (6) := More (0).Funding.Period;
      if Service_Grant then
         Regions.Endow (Map (0));
         if Board_Grant then Regions.Board (Map (0)); end if;
      end if;
      Pool (0).State := Running;
      Pool (0).Turn := (if Period_MS = 0 then Budget else Ticks'Last);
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

   procedure Delegate (Id, To : Word; Add : Boolean) is
      I : constant Slot := Find (Id);
      J : constant Slot := Find (To);
      Code : Status;
   begin
      if I = 0 or I = J or Pool (I).State /= Ready or
        (To /= 0 and (J = 0 or Pool (J).State not in Ready | Running))
      then
         Reply (Denied);
         return;
      end if;
      Assign (Pool (I).Rule, Pool (Current).Id, To, Pool (J).Rule.Owner, J, Add, Code);
      Reply (Code);
   end Delegate;

   procedure Run (Id, Limit, Now : Word)
     with Post =>
       (for all C in CPU => (if C /= Here then Targets (C) = Targets'Old (C)))
       and then (if Current /= Current'Old then
         Pool'Old (Current).State = Ready and Pool'Old (Current).Id = Id
         and May_Run (Pool'Old (Current).Rule, Pool'Old (Current'Old).Id, Current'Old)
         and Pool (Current'Old).State = Waiting and Pool (Current).Caller = Current'Old
         and Targets (Here) (2) in 1 .. Limit
         and (Pool'Old (Current).Credit.Left > 0
              or Now >= More'Old (Current).Funding.Deadline)
         and (for all J in Slot =>
              (if J /= Current then Pool (J).Credit = Pool'Old (J).Credit)))
   is
      I : constant Slot := Find (Id);
      Bill : Word;
   begin
      if I = 0 or else not May_Run (Pool (I).Rule, Pool (Current).Id, Current) then
         Reply (Denied);
      elsif Pool (I).State /= Ready or More (I).Asleep then
         Reply (Busy);
      elsif Limit not in 1 .. Ticks'Last then
         Reply (No_Time);
      else
         Account (Pool (I).Credit, More (I).Funding, Now, 0, Bill);
         pragma Assert (Bill = 0);
         if Pool (I).Credit.Left = 0 then
            Reply (No_Time, More (I).Funding.Deadline);
            return;
         end if;
         Pool (Current).State := Waiting;
         Pool (I).Caller := Current;
         Pool (I).State := Running;
         Pool (I).Turn := Limit;
         More (I).Core := Here;
         More (I).Started := True;
         Current := I;
         Choose (Here, I);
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
         pragma Loop_Invariant (for all K in Slot range J .. Slot'Last => not Release (K));
         pragma Loop_Invariant (for all K in Slot range 1 .. J - 1 =>
           (if Release (K) then Pool (K).State in Ready | Finished));
         if Within (J, I) then
            Child := Pool (J).Credit;
            if More (J).Funding.Period /= 0 or Pool (J).State not in Ready | Finished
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
         pragma Loop_Invariant (for all K in Slot range J .. Slot'Last =>
           (if Release (K) then Pool (K).State in Ready | Finished));
         if Release (J) then
            Retire (J);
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
                   and May_Run (Pool'Old (I).Rule, Pool'Old (Current).Id, Current)
                   and Pool (I).State = Running and More (I).Detached
                   and Targets (Index) (2) <= Pool'Old (I).Credit.Left
                else Pool (I) = Pool'Old (I)))
          else Pool = Pool'Old)
   is
      I : constant Slot := Find (Id);
   begin
      if I = 0 or Index not in 1 .. Last_CPU or Here /= 0
        or not May_Run (Pool (I).Rule, Pool (Current).Id, Current)
      then
         Reply (Denied);
      elsif Targets (Index) (2) /= 0 or Pool (I).State /= Ready or More (I).Asleep then
         Reply (Busy);
      elsif Limit not in 1 .. Ticks'Last or Pool (I).Credit.Left = 0
        or (More (I).Funding.Period /= 0 and Limit < More (I).Funding.Allowance)
      then
         Reply (No_Time);
      else
         More (I).Detached := True;
         More (I).Core := Index;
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
        or PC mod 4 /= 0 or Tag not in 16 .. 127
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

   --  Board authority may provision an unstarted child. Optionally give
   --  one constructor access to the staging pool, or make that constructor
   --  the child's owner while retaining a run right for the creator.
   procedure Provision (I : Slot; Amount, Period, Owner : Word) is
      J : constant Slot := Find (Owner);
   begin
      if Current /= 0 or I = 0 or More (I).Started or More (I).Installed
        or Pool (I).Parent /= 0 or More (I).Funding.Period /= 0
        or Amount not in 1 .. Ticks'Last or Period < Amount or Period > Ticks'Last
      then
         Reply (Denied);
         return;
      end if;
      if Owner = Pool (0).Id and (Pool (I).Credit.Mask and Construct) /= 0 and Issuer = 0 then
         --  End init's setup authority before the first endpoint grant.
         if Board_Grant then
            Regions.Close_Board (Map (0));
            Invalidate (Effective (0, More (0).ASID));
         end if;
         Issuer := I;
         Regions.Endow (Map (I));
      elsif J /= 0 and J = Issuer and J /= I then
         Pool (I).Parent := J;
         Pool (I).Rule := (Owner, (0 => Pool (0).Id, others => 0));
      else
         Reply (Denied);
         return;
      end if;
      More (I).Funding := (Amount, Period, 0);
      Pool (I).Credit.Left := Amount;
      Reply (OK);
   end Provision;

   --  Reuse a finished periodic leaf's reservation in place. The owner
   --  cannot change the image, entry argument, grant or renewal deadline.
   --  Prepare drops old runners, links, pending events and extra mappings.
   procedure Reissue (I : Slot)
     with Pre => I /= 0 and I /= Current and Pool (I).Rule.Owner = Pool (Current).Id,
       Post => (if Frames (Current).X (0) = Status'Pos (OK) then
         Pool'Old (I).State = Finished and More'Old (I).Funding.Period /= 0
         and Pool (I).State = Ready and Pool (I).Id = Last_Id and Last_Id > Last_Id'Old
         and (Pool'Old (I).Credit.Mask and Construct) = 0
         and not More'Old (I).Installed and not More'Old (I).Detached
         and More (I).Program = More'Old (I).Program
         and More (I).Initial_Arg = More'Old (I).Initial_Arg
         and Pool (I).Credit = Pool'Old (I).Credit
         and More (I).Funding = More'Old (I).Funding
         and Pool (I).Rule = (Pool (Current).Id, Nobody)
         and not More (I).Started and More (I).Links = Port_Set'(others => 0))
   is
      Saved : constant Extra := More (I);
      G : constant Grant := Pool (I).Credit;
   begin
      if Pool (I).State /= Finished or Saved.Funding.Period = 0
        or Saved.Installed or Saved.Detached or (G.Mask and Construct) /= 0
        or Last_Id = Word'Last
      then
         Reply (Denied);
         return;
      end if;
      Last_Id := Last_Id + 1;
      Retire (I);
      Fresh_Memory (Regions.Backing (I), Regions.Template (Saved.Program));
      Prepare (I, Saved.Program, Saved.Initial_Arg, G);
      More (I).Funding := Saved.Funding;
      Reply (OK, Last_Id);
   end Reissue;

   procedure Delay_Until (Deadline : Word) is
   begin
      Alarm (Here) := Deadline;
      Targets (Here) (2) := Targets (Here) (2) or 2 ** 62;
   end Delay_Until;

   --  A notification can race the receiver's cutoff between a mailbox
   --  read and Park. Latch it even if the recipient is off CPU. Only a
   --  committed interrupt wait needs a hardware wake.
   procedure Signal (I : Slot)
     with Post => (if not More'Old (I).Asleep then More (I).Pending)
   is
   begin
      if not More (I).Asleep then
         More (I).Pending := True;
      elsif More (I).Funding.Period /= 0 then
         Wake (More (I).Core);
      else
         More (I).Asleep := False;
      end if;
   end Signal;

   procedure Bind_Device (I : Slot)
     with Post =>
       (if Bound /= Bound'Old then
          Board_Grant and Primary_Grant and Bound'Old = 0 and Bound = Pool (I).Id and Bound /= 0
          and Pool (I).Rule.Owner = Pool (Current).Id
          and More (I).Installed and not More (I).Started)
   is
      OK_Map : Boolean;
   begin
      if Primary_Grant and then Can_Bind (Board_Grant, More (I).Installed, More (I).Started,
                   Bound, Pool (I).Id, Pool (I).Rule.Owner, Pool (Current).Id)
      then
         Regions.Attach (Map (I), OK_Map);
         if OK_Map then
            Bound := Pool (I).Id;
            Reply (OK);
            return;
         end if;
      end if;
      Reply (Denied);
   end Bind_Device;

   --  The old owner is trapped. Its other CPUs may retain translations.
   --  Break before make, including completion of the old tag's broadcast.
   --  The second barrier sequence publishes the new leaf before return.
   --  A seal is a handoff to the same actor with write authority removed.
   --  The block stays pinned even if that actor is subsequently collected.
   procedure Transfer (Source, Dest : Slot)
     with Pre => not Frozen and Revision in 1 .. Word'Last - 1
       and Map (Source) (Regions.Block_Index) = Regions.Block_RW
       and (Source = Dest or Map (Dest) (Regions.Block_Index) = 0),
       Post => Revision = Revision'Old + 1 and Frozen = (Source = Dest)
         and (if Source /= Dest then Map (Source) (Regions.Block_Index) = 0)
         and Map (Dest) (Regions.Block_Index) =
           (if Frozen then Regions.Block_RO else Regions.Block_RW)
         and (for all I in Slot => (if I /= Source and I /= Dest then Map (I) = Map'Old (I)))
   is
   begin
      Map (Source) (Regions.Block_Index) := 0;
      Invalidate (Effective (Source, More (Source).ASID));
      Frozen := Source = Dest;
      Map (Dest) (Regions.Block_Index) := (if Frozen then Regions.Block_RO else Regions.Block_RW);
      Invalidate (Effective (Dest, More (Dest).ASID));
      Revision := Revision + 1;
   end Transfer;

   procedure Grant_Read (I : Slot)
     with Pre => Frozen and Map (I) (Regions.Block_Index) = 0 and not More (I).Started,
       Post => Map (I) (Regions.Block_Index) = Regions.Block_RO and Frozen
         and (for all J in Slot => (if J /= I then Map (J) = Map'Old (J)))
   is
   begin
      Map (I) (Regions.Block_Index) := Regions.Block_RO;
   end Grant_Read;

   --  Once published, even a valid former owner can only gain read aliases.
   procedure Exchange (Op, Id, A, B : Word)
     with Post => (if Frozen'Old then Frozen and Revision = Revision'Old
       and (for all S in Slot =>
          Map (S) (Regions.Block_Index) = Map'Old (S) (Regions.Block_Index)
          or Map (S) (Regions.Block_Index) = Regions.Block_RO))
   is
      From_Left : constant Boolean := Pool (Current).Id = Left_Id;
      I : constant Slot := Find
        (if Op in 24 | 28 then Id elsif Op = 27 then Pool (Current).Id
         elsif From_Left then Right_Id else Left_Id);
      J : constant Slot := (if Op = 24 then Find (A) else 0);
      K : constant Pages.Slot := Regions.Block_Index;
   begin
      if I = 0 then Reply (Denied);
      elsif Op = 28 then
         if Current /= 0 or not Frozen or A /= Revision
           or Pool (I).Rule.Owner /= Pool (0).Id or More (I).Started or Map (I) (K) /= 0
         then Reply (Denied); return; end if;
         Grant_Read (I);
         Reply (OK, Revision);
      elsif Frozen then Reply (Denied);
      elsif Op = 24 then
         if Current /= 0 or Left_Id /= 0 or J = 0 or J = I or B > 2
           or Pool (I).Rule.Owner /= Pool (0).Id or Pool (J).Rule.Owner /= Pool (0).Id
           or More (I).Started or More (J).Started
           or Map (I) (K) /= 0 or Map (J) (K) /= 0
         then Reply (Denied); return; end if;
         Left_Id := Id;
         Right_Id := A;
         if B /= 2 then
            Map (I) (K) := Regions.Block_RW;
            if B = 0 then Map (J) (K) := Regions.Block_RO;
            else Revision := 1;
            end if;
         end if;
         Reply (OK);
      elsif (not From_Left and Pool (Current).Id /= Right_Id) or (I = Current and Op /= 27) then Reply (Denied);
      elsif Op in 25 | 27 then
         if Id /= Revision or Revision not in 1 .. Word'Last - 1
           or Map (Current) (K) /= Regions.Block_RW or (I /= Current and Map (I) (K) /= 0)
           or Pool (I).State = Finished
         then Reply (Denied); return; end if;
         Transfer (Current, I);
         Reply (OK, Revision);
      elsif Revision /= 0 or Map (Current) (K) /= 0 then Reply (Denied);
      elsif Id = 0 then
         if Inbox (not From_Left).Full then Reply (Busy); return; end if;
         Inbox (not From_Left) := (True, A);
         Reply (OK);
      elsif Id = 1 then
         if not Inbox (From_Left).Full then Reply (Busy); return; end if;
         Inbox (From_Left).Full := False;
         Reply (OK, Inbox (From_Left).Value);
      else Reply (Denied);
      end if;
   end Exchange;

   procedure Control (Op, Id, A, B, D : Word) is
      I : constant Slot := Find (Id);
      J : Pages.Slot;
   begin
      if Op = 14 and More (Current).Funding.Period /= 0 then
         Reply (OK);
         if Id /= 0 then
            Delay_Until (Id);
         elsif More (Current).Pending then
            More (Current).Pending := False;
         else
            More (Current).Asleep := True;
            Targets (Here) (2) := Targets (Here) (2) or 2 ** 63;
         end if;
      elsif Op = 21 and May_Arm (Bound, Pool (Current).Id) then
         Enable_Line := (if Regions.Apple then 2 else 16);
         Reply (OK);
      elsif not Service_Grant or (Current /= 0 and Current /= Issuer) then
         Reply (Denied);
      elsif Op = 22 and Board_Grant then
         declare
            Sequence : constant Word := Events;
         begin
            Reply (OK, Sequence);
         end;
      elsif Op = 18 then
         Provision (I, A, B, D);
      elsif Op = 8 then
         Install (Id, A);
      elsif I = 0 or Pool (I).Rule.Owner /= Pool (Current).Id then
         Reply (Denied);
      elsif Op = 23 and I /= Current then
         Reissue (I);
      elsif Op = 9 and not More (I).Started and A in Regions.Page_Number
        and B in 16#4000_0000# .. 16#401F_FFFF# and B mod 4096 = 0 and D <= 1
      then
         J := Regions.Leaf_At (B);
         if Map (I) (J) /= 0 then Reply (Denied); return; end if;
         Map (I) (J) := Regions.Shared_Leaf (A, D = 1);
         Reply (OK);
      elsif Op = 10 and A < 8 and Find (B) /= 0 and Id /= B
        and Pool (Find (B)).Rule.Owner = Pool (Current).Id
      then
         More (I).Links (Natural (A)) := B;
         Reply (OK);
      elsif Op = 17 then
         Signal (I);
         Reply (OK);
      elsif not More (I).Installed then
         Reply (Denied);
      elsif Op = 20 and A = 0 and Primary_Grant and Issuer /= 0 and Current = Issuer then
         Bind_Device (I);
      elsif Op = 20 and Issuer /= 0 and Current = Issuer and A in 1 .. Regions.Extension'Pos (Regions.Extension'Last) + 1 then
         declare
            Kind : constant Regions.Extension := Regions.Extension'Val (A - 1);
            Mapped : Boolean := False;
         begin
            if Can_Bind (Board_Grant, More (I).Installed, More (I).Started,
                         Pinned (Kind), Pool (I).Id, Pool (I).Rule.Owner, Pool (Current).Id)
            then
               Regions.Attach_Extra (Map (I), Kind, Mapped);
            end if;
            if Mapped then
               Pinned (Kind) := Pool (I).Id;
               Reply (OK);
            else Reply (Denied);
            end if;
         end;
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
         Retire (I);
         Pool (I) := Unused;
         More (I) := Clear;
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
            Signal (I);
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
         W : Window renames More (Caller).Funding;
         Bill : Word;
      begin
         --  Reaching a trap proves any previous WFI has returned.
         if W.Period /= 0 then More (Caller).Asleep := False; end if;
         Account (C.Credit, W, Now, Elapsed, Bill);
         --  A periodic remote reservation is bounded by its own allowance.
         --  Ordinary remote and nested runs retain a single finite turn.
         if W.Period = 0 or else (Caller /= 0 and not More (Caller).Detached) then
            C.Turn := C.Turn - Word'Min (Bill, C.Turn);
         end if;
         if W.Period /= 0 and C.Credit.Left = 0 and Cause <= Last_Trap then
            if Cause /= 0 then F.PC := F.PC - 4; end if;
            if Caller = 0 or More (Caller).Detached then
               --  No synchronous caller. Only this PE waits for renewal.
               C.Credit.Left := W.Allowance;
               Select_Frame;
               Delay_Until (W.Deadline);
               W.Deadline := W.Deadline + W.Period;
            else
               --  Return immediately. Run checks the deadline on every retry.
               Stop (Paused);
               Reply (No_Time, W.Deadline);
            end if;
         elsif C.Credit.Left = 0 and W.Period = 0 and not More (Caller).Installed then
            Stop (Expired);
         elsif Cause > Last_Trap then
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
               when 3 | 19 => Delegate (F.X (0), F.X (1), Cause = 19);
               when 4 => Run (F.X (0), F.X (1), Now);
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
               when 24 .. 28 => Exchange (Cause, F.X (0), F.X (1), F.X (2));
               when others => Control (Cause, F.X (0), F.X (1), F.X (2), F.X (3));
            end case;
         end if;
      end;
   end Trap;
end Machine;
