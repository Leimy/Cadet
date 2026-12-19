with Accounts;
with Keel; use Keel;
with Replies; use Replies;

package Tail with SPARK_Mode is
   type Frame is array (0 .. 33) of Word with Component_Size => 64;
   type Frames is array (Actor) of Frame;
   type Report is array (0 .. 15) of Word;
   type Bank is record
      Saved : Frames;
      Next, Timer : Word;
      Stats : Report;
   end record with Convention => C;
   for Bank use record
      Saved at 0 range 0 .. 10879;
      Next at 1360 range 0 .. 63;
      Timer at 1368 range 0 .. 63;
      Stats at 1376 range 0 .. 1023;
   end record;
   type Phase is (Start_A, Forward, Compute, Start_B, Serve_B,
                  Try_Reply, Try_Cancel, Wake_A, Late_Reply, Late_Cancel,
                  Finish_B, Wake_B);
   Running : constant array (Phase) of Actor :=
     (Client_A, Mux, Compiler, Client_B, Mux,
      Compiler, Callback_A, Client_A, Compiler, Callback_A, Mux, Client_B);
   function Offset (P : Phase) return Word is (Word (Actor'Pos (Running (P))) * 272);
   type Context is record
      P : Phase;
      Calls : Table;
      Money : Accounts.Ledger;
      Hz, Previous, Scenario, Stopped, Frozen_B, Other_Time : Word;
      Snapshot : Frame;
   end record;
   S : Context;
   Initial_Time : constant := 2 ** 40;
   Halt : constant := 2;
   Passed : constant := 1;
   SVC : constant Word := 16#5600_0000#;
   IRQ : constant Word := Word'Last;

   procedure Start (Now, Frequency : Word)
     with Export, Convention => C, External_Name => "tail_start",
       Global => (Output => S), Post => S.Calls = Initial and S.P = Start_A;

   procedure Dispatch (ESR, Now : Word; F : in out Bank)
     with Export, Convention => C, External_Name => "tail_dispatch",
       Global => (In_Out => S),
       Post => (if F.Next not in Halt | Passed then F.Next = Offset (S.P))
         and (if S'Old.P in Try_Reply .. Late_Cancel then
                 F.Saved (Mux) = F'Old.Saved (Mux)
                 and F.Saved (Client_B) = F'Old.Saved (Client_B)
                 and S.Calls (B) = S'Old.Calls (B)
                 and S.Money.B = S'Old.Money.B)
         and (if S'Old.P in Late_Reply | Late_Cancel then
                 S.Calls = S'Old.Calls and S.Money.A = S'Old.Money.A
                 and F.Saved (Client_A) = F'Old.Saved (Client_A))
         and (if S'Old.P in Finish_B | Wake_B then
                 S.Calls (A) = S'Old.Calls (A) and S.Money.A = S'Old.Money.A
                 and F.Saved (Client_A) = F'Old.Saved (Client_A))
         and (if S'Old.P = Forward and S.P = Compute then
                 S.Calls (A).State = At_Compiler
                 and S.Calls (A).Ticket = S'Old.Calls (A).Ticket)
         and (if S'Old.P in Try_Reply | Try_Cancel and S.P = Wake_A then
                 F.Next = Offset (Wake_A)
                 and F.Saved (Client_A) (1) =
                   (if S'Old.P = Try_Reply then S'Old.Calls (A).Ticket else 0)
                 and S.Calls (A).State =
                   (if S'Old.P = Try_Reply then Replied else Canceled));
end Tail;
