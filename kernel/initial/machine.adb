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
   type Accounts is array (Slot) of Grant;
   type Tables is array (Slot) of Pages.Tables;
   Map : Tables with Import, Convention => C, External_Name => "initial_tables", Alignment => 4096;
   Frames : Saved := (others => ((others => 0), 0, 0, 0))
     with Export, Convention => C, External_Name => "initial_frames", Alignment => 16;
   Funds : Accounts := (others => Empty);
   Current : Slot := 0;
   Frequency : Word := 0;

   --  The assembly return path consumes these words. A zero allowance
   --  means that the last continuation has terminated.
   type Target is array (0 .. 2) of Word;
   Resume : Target := (others => 0)
     with Export, Convention => C, External_Name => "initial_target";
   procedure Fresh_Memory (Address : Word)
     with Import, Convention => C, External_Name => "fresh_memory",
          Global => null, Always_Terminates;

   procedure Select_Frame is
   begin
      Resume := (Current, Regions.Root (Current) or ((Current + 1) * 2 ** 48),
                 Funds (Current).Left);
   end Select_Frame;

   procedure Prepare (Arg : Word; G : Grant) is
   begin
      Funds (Current) := G;
      Regions.Build (Map (Current), Current, G.Mask);
      Frames (Current) :=
        ((Arg, G.Mask, G.Free, G.Left, Frequency, others => 0),
         Regions.Stack_Top, Regions.Code_Base, 16#340#);
      Select_Frame;
   end Prepare;

   procedure Boot (Hz, Mask, Spare, Milliseconds : Word) is
      Budget : Word;
   begin
      if Hz = 0 or else Milliseconds > Word'Last / Hz then
         Resume := (others => 0);
         return;
      end if;
      Budget := Hz * Milliseconds / 1000;
      if Mask > Rights'Last or Spare > Slot'Last
        or Budget not in 1 .. Ticks'Last
      then
         Resume := (others => 0);
         return;
      end if;
      Frequency := Hz;
      Current := 0;
      Prepare (0, (Mask, Spare, Budget));
      --  Entry code activates the first root before copying the template.
   end Boot;

   procedure Retire (Why : Status; Value : Word) is
      Child : Grant := Funds (Current);
      Parent : Grant;
   begin
      if Current = 0 then
         Resume := (others => 0);
         return;
      end if;
      Parent := Funds (Current - 1);
      if Parent.Free + Child.Free + 1 > Slot'Last
        or Parent.Left + Child.Left > Ticks'Last
      then
         Resume := (others => 0);
         return;
      end if;
      Frames (Current - 1).X (3) := Child.Left;
      Reclaim (Parent, Child);
      Funds (Current) := Child;
      Current := Current - 1;
      Funds (Current) := Parent;
      Frames (Current).X (0) := Status'Pos (Why);
      Frames (Current).X (1) := Value;
      Frames (Current).X (2) := Parent.Left;
      Select_Frame;
   end Retire;

   procedure Trap (Cause, Elapsed : Word) is
      Caller : constant Slot := Current;
      X : Registers renames Frames (Caller).X;
      Child : Grant;
      Reply : Status;
   begin
      Charge (Funds (Current), Elapsed);
      if Funds (Current).Left = 0 then
         Retire (Expired, 0); -- a late SVC cannot start anything
      elsif Cause = 0 then
         Select_Frame; -- spurious interrupt
      elsif Cause = 1 then
         Split (Funds (Current), (X (0), X (1), X (2), X (3)), Child, Reply);
         if Reply /= OK then
            X (0) := Status'Pos (Reply);
            X (1) := 0;
            X (2) := Funds (Current).Left;
            X (3) := 0;
            Select_Frame;
         elsif Current + Child.Free + 1 > Slot'Last then
            Resume := (others => 0); -- inconsistent internal allocation
         else
            Current := Current + 1;
            Fresh_Memory (Regions.Backing (Current));
            Prepare (X (4), Child);
         end if;
      elsif Cause = 2 then
         Retire (OK, X (0));
      else
         Retire (Fault, 0);
      end if;
   end Trap;
end Machine;
