with Keeper_Policy;
with Desktop_Ports; use Desktop_Ports;
package body Desk_Book with SPARK_Mode is
   Input : constant Word := Shared + 18 * 4096;
   Output : constant Word := Shared + 19 * 4096;
   --  Sequence precedes the request and the reply. See desktop-book.h.
   Op : constant Word := Input + 8;
   Target : constant Word := Op + 8;
   Amount : constant Word := Target + 8;
   Status : constant Word := Output + 8;
   Keeper, Hz, Sequence, Credit, Recoveries : Word := 0;
   subtype Channel is Word range 0 .. 7;
   Active : array (Channel) of Word := (others => 0);
   Pending, Recipient, Allowance : Word := 0;

   procedure Run is
      R : Report;
      Ack, Result : Word;
      Recovered : Boolean := False;
   begin
      Sequence := Sequence + 1;
      Store (Op + 48, Hz);
      Store (Input, Sequence);
      Call (17, Keeper);
      --  The issuer calls its child directly. No packet or frame can
      --  schedule this execution. Only one reserve per transaction.
      loop
         if Credit = 0 then
            Credit := Keeper_Policy.Reserve (Hz, Credit, Recovered);
            Require (Credit /= 0);
            Recoveries := Recoveries + 1;
            Recovered := True;
            Call (11, Keeper, Credit);
         end if;
         Control (4, Keeper, Hz / 500, 0, 0, R);
         Require (R.Status in Paused | No_Time | 7);
         Control (12, Keeper, 0, 0, 0, R);
         Require (R.Status = 0 and R.Value in 1 .. 3 and R.Left <= Credit);
         Credit := R.Left;
         Ack := Load (Output);
         exit when R.Value = 2 or (Credit = 0 and Ack = Sequence);
      end loop;
      Result := Load (Status);
      Require (Ack = Sequence and Result /= Word'Last);
   end Run;

   procedure Open (Link_Port : in out Link; Rate, PC : Word) is
      R : Report;
   begin
      Require (PC /= 0 and Rate in 1_000_000 .. 8_000_000_000);
      Hz := Rate;
      Startup := (1, 48, 9, 0, Hz, 9, others => 0);
      Control (8, PC, 36, 0, 0, R);
      Require (R.Status = 0);
      Keeper := R.Value;
      Store (Input, 0);
      Store (Output, 0);
      Call (9, Keeper, 18, 16#400B_3000#, 0);
      Call (9, Keeper, 19, 16#400B_2000#, 1);
      Call (20, Keeper, 1);
      Call (20, Keeper, 2);
      Credit := Hz / 1000;
      Call (11, Keeper, Credit);
      Store (Op, 15);
      Run;
      Send (Link_Port, 9);
   end Open;

   procedure Request (Link_Port : in out Link) is
      V, Octet, Action, Slot, Ms : Word;
   begin
      Require (Pending = 0);
      for K in Word range 0 .. 31 loop
         V := 0;
         for J in 0 .. 7 loop
            Receive (Link_Port, Octet);
            V := V or Octet * 2 ** (8 * J);
         end loop;
         Store (Op + 8 * K, V);
      end loop;
      Action := Load (Op);
      Slot := Load (Target);
      Ms := Load (Amount);
      if Action > 14 or Slot not in Channel then Fail; end if;
      if Action = 14 then
         --  Passive inspection must never debit or wake the bookkeeper.
         Send (Link_Port, Hz);
         Send (Link_Port, Credit);
         Send (Link_Port, Recoveries);
         return;
      end if;
      Store (Op + 40, Active (Slot));
      Run;
      V := Load (Status);
      if Action in 0 | 2 and V = 1 then
         Require (Ms in 1 .. 250 and Active (Slot) = 0);
         Pending := Load (Status + 8);
         Require (Pending /= 0);
         Recipient := Slot;
         Allowance := Ms * Hz / 1000;
      end if;
      for K in Word range 0 .. 47 loop
         V := Load (Status + 8 * K);
         Send (Link_Port, V);
      end loop;
   end Request;

   procedure Check_Next (Grant : Boolean) is
   begin
      Require (Grant = (Pending /= 0));
   end Check_Next;

   procedure Issue (Slot, Id, Ticks : Word) is
   begin
      if Slot not in Channel then Fail; end if;
      Require (Keeper_Policy.Delivery (Pending, Recipient, Allowance, Slot, Ticks)
               and Active (Slot) = 0 and Id /= 0);
      Active (Slot) := Pending;
      Pending := 0;
      Call (11, Id, Ticks);
   end Issue;

   procedure Settle (Slot, Left : Word) is
      Result : Word;
   begin
      if Slot not in Channel then Fail; end if;
      if Active (Slot) = 0 then return; end if;
      Store (Op, 16);
      Store (Target, Slot);
      Store (Amount, Left);
      Store (Op + 40, Active (Slot));
      Run;
      Result := Load (Status);
      Require (Result = 0);
      Active (Slot) := 0;
   end Settle;

   procedure Close is
      R : Report;
   begin
      Require (Pending = 0 and (for all Id of Active => Id = 0));
      Control (13, Keeper, 0, 0, 0, R);
      Require (R.Status = 0 and R.Value = Credit);
   end Close;
end Desk_Book;
