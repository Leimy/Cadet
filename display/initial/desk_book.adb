with Keeper_Policy;
with Disk_Service;
with Desktop_Ports; use Desktop_Ports;
package body Desk_Book with SPARK_Mode is
   function Input return Word is (Disk_Service.Input (Disk_Service.Ledger));
   function Output return Word is (Disk_Service.Output (Disk_Service.Ledger));
   --  Sequence precedes the request and the reply. See desktop-book.h.
   function Op return Word is (Input + 8);
   function Target return Word is (Op + 8);
   function Amount return Word is (Target + 8);
   function Status return Word is (Output + 8);
   Hz : Word := 0;
   subtype Channel is Word range 0 .. 7;
   Active : array (Channel) of Word := (others => 0);
   Pending, Recipient, Allowance : Word := 0;

   Pinned : array (Channel) of Boolean := (others => False);
   Identities : array (Channel) of Digest := (others => (others => 0));

   procedure Pin (Slot : Word; Identity : Digest) is
   begin
      Identities (Slot) := Identity;
      Pinned (Slot) := True;
   end Pin;

   procedure Run is
   begin
      Store (Op + 48, Hz);
      Disk_Service.Run (Disk_Service.Ledger);
   end Run;

   procedure Open (Link_Port : in out Link; Rate, PC : Word) is
   begin
      Hz := Rate;
      Disk_Service.Open (Disk_Service.Ledger, Rate, PC);
      Store (Op, 15);
      Run;
      Send (Link_Port, 9);
   end Open;

   procedure Start (Slot, Id, Boot, Limit : Word; Name : Label; Ticks, Attempt : out Word) is
      Result, Ms : Word;
   begin
      Require (Pending = 0 and Active (Slot) = 0 and Pinned (Slot));
      Ticks := 0;
      Attempt := 0;
      for K in Word range 0 .. 31 loop Store (Op + 8 * K, 0); end loop;
      Store (Op, 17);
      Store (Target, Slot);
      Store (Amount, Limit);
      Store (Op + 56, Boot);
      for I in Digest'Range loop
         Store (Op + 64 + 8 * Word (I), Identities (Slot) (I));
      end loop;
      for I in Label'Range loop Store (Op + 256 + Word (I) * 8, Name (I)); end loop;
      Run;
      Result := Load (Status);
      if Result /= 1 then return; end if;
      Attempt := Load (Status + 8);
      Ms := Load (Status + 16);
      if Ms not in 1 .. Limit or Attempt = 0 then Fail; end if;
      Ticks := Ms * Hz / 1000;
      if Ticks = 0 then Fail; end if;
      Pending := Attempt;
      Recipient := Slot;
      Allowance := Ticks;
      Issue (Slot, Id, Ticks);
   end Start;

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
         Send (Link_Port, Disk_Service.Remaining (Disk_Service.Ledger));
         Send (Link_Port, Disk_Service.Renewals (Disk_Service.Ledger));
         return;
      end if;
      --  The console never supplies an image identity.
      if Action in 0 | 2 then
         Require (Pinned (Slot));
         for I in Digest'Range loop
            Store (Op + 64 + 8 * Word (I), Identities (Slot) (I));
         end loop;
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
   begin
      Require (Pending = 0 and (for all Id of Active => Id = 0));
      Disk_Service.Close (Disk_Service.Ledger);
   end Close;
end Desk_Book;
