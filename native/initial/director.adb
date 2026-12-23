with Grants; use Grants;
with Actors; use Actors;
function Director (Arg, Mask, Spare, Budget, Hz : Word) return Word
  with SPARK_Mode, Side_Effects
is
   use type Word;
   Worker_Image : constant Word := 1;
   Policy_Image : constant Word := 2;
   Work, Scheduler : Word;
   R : Receipt;

   procedure Fail with Import, Convention => C, External_Name => "__gnat_last_chance_handler",
     No_Return, Global => null;
   procedure Require (Condition : Boolean) is
   begin
      if not Condition then
         Put ("FAIL delegation check" & ASCII.LF);
         Fail;
      end if;
   end Require;
   procedure Expect (Receipt_Data : Receipt; Code : Status) is
   begin
      Require (Receipt_Data.Code = Status'Pos (Code));
   end Expect;
   procedure Start_Work (Input, Amount : Word) is
      Ack : Receipt;
   begin
      Create (Construct, 0, 0, Amount, Input, Worker_Image, Ack);
      Expect (Ack, OK);
      Work := Ack.Value;
   end Start_Work;
   procedure Start_Policy (Mode : Word) is
      Ack : Receipt;
   begin
      --  Only a selector and a test mode cross this interface.
      Create (Construct, 0, 0, Budget / 5, Work * 16 + Mode, Policy_Image, Ack);
      Expect (Ack, OK);
      Scheduler := Ack.Value;
   end Start_Policy;
   procedure Allow is
      Ack : Receipt;
   begin
      Delegate (Work, Scheduler, Ack);
      Expect (Ack, OK);
   end Allow;
   procedure Step (Code : Status) is
      Ack : Receipt;
   begin
      Run (Scheduler, Ticks'Last, Ack);
      Expect (Ack, Code);
      Require (Ack.Value = 0 and Ack.Returned = 0);
   end Step;
   procedure Check_Work is
   begin
      Collect (Work, R);
      Expect (R, OK);
      Require (R.Value = 42 and R.Returned in 1 .. Budget / 4);
   end Check_Work;
begin
   Require (Arg = 0 and Mask = (Construct or Console) and Spare >= 2);
   Start_Work (6, Budget / 4);
   Start_Policy (0);
   Collect (Work, R);
   Expect (R, Busy);
   Put ("created two suspended actors" & ASCII.LF);
   Step (Paused);
   Put ("PASS selector alone denied" & ASCII.LF);
   Allow;
   Step (Paused);
   Delegate (Work, 0, R);
   Expect (R, OK);
   Step (Paused);
   Put ("PASS run revoked between turns" & ASCII.LF);
   Allow;
   Step (OK);
   Collect (Scheduler, R);
   Expect (R, OK);
   Require (R.Value = 2 and R.Returned in 1 .. Budget / 5);
   declare
      Left : constant Word := R.Remaining;
      Policy_Refund : constant Word := R.Returned;
   begin
      Check_Work;
      Require (R.Remaining <= Left + R.Returned and R.Remaining <= Budget);
      Put ("PASS owner collected 42 after two turns" & ASCII.LF);
      Put ("scheduler ticks="); Put (Budget / 5 - Policy_Refund);
      Put (" worker ticks="); Put (Budget / 4 - R.Returned);
      Put (" owner balance="); Put (R.Remaining); Put ((1 => ASCII.LF));
   end;
   Collect (Work, R);
   Expect (R, Denied);

   --  Exercise both directions of isolation with live grants. A policy
   --  fault must leave the saved worker resumable by its owner.
   declare
      Old : constant Word := Work;
   begin
      Start_Work (6, Budget / 4);
      Run (Old, Ticks'Last, R);
      Expect (R, Denied);
   end;
   Start_Policy (1);
   Allow;
   Step (Fault);
   Collect (Scheduler, R);
   Expect (R, Fault);
   Start_Policy (2);
   Step (Paused);
   Allow;
   Step (Fault);
   Collect (Scheduler, R);
   Expect (R, Fault);
   Run (Work, Ticks'Last, R);
   Expect (R, OK);
   Check_Work;
   Require (R.Remaining <= Budget);
   Put ("PASS private data read and stack write faulted, worker resumed" & ASCII.LF);
   Put ("PASS no duplicate refund or inherited run right on reuse" & ASCII.LF);

   Start_Work (0, Hz / 80);
   Start_Policy (3);
   Allow;
   Step (OK);
   Collect (Scheduler, R);
   Expect (R, OK);
   Require (R.Value = 2 and R.Returned > 0);
   Collect (Work, R);
   Expect (R, Expired);
   Require (R.Returned = 0);
   Put ("PASS scheduler chose 1 ms, worker exhausted only its own grant" & ASCII.LF);
   return 42;
end Director;
