with Accounts; use Accounts;
with Keel; use Keel;

package Session with SPARK_Mode is
   type Actor is (Client_A, Client_B, Mux, Worker_A, Worker_B, Cleaner, Callback);

   type Right is (Empty, Call_Mux, Call_Compiler, Cancel_Own);
   subtype Slot is Word range 1 .. 8;
   type Slots is array (Slot) of Right;
   Grants : constant array (Actor) of Slots :=
     (Client_A | Client_B => (1 => Call_Mux, 2 => Cancel_Own, others => Empty),
      Mux => (1 => Call_Compiler, others => Empty),
      others => (others => Empty));
   function Has (Who : Actor; Id : Word; R : Right) return Boolean is
     (Id in Slot and then Grants (Who) (Id) = R);

   type Frame is array (0 .. 33) of Word with Component_Size => 64;
   type Frames is array (Actor) of Frame;
   type Report is array (0 .. 15) of Word with Component_Size => 64;
   type Bank is record
      Saved : Frames;
      Next, Timer : Word;
      Stats : Report;
   end record with Convention => C;
   for Bank use record
      Saved at 0 range 0 .. 15231;
      Next at 1904 range 0 .. 63;
      Timer at 1912 range 0 .. 63;
      Stats at 1920 range 0 .. 1023;
   end record;

   type Phase is (Start_A, Park_A, Start_B, Select_A, Compile_A, Cancel_A, Return_A, Notify_A,
                  Cleanup_A, Select_B, Compile_B, Return_B, Notify_B);
   Running : constant array (Phase) of Actor :=
     (Client_A, Mux, Client_B, Mux, Worker_A, Callback, Mux, Client_A,
      Cleaner, Mux, Worker_B, Mux, Client_B);
   function Bills_A (P : Phase) return Boolean is
     (P in Start_A | Park_A | Compile_A | Cancel_A | Return_A | Notify_A);

   type Result is (Pending, Completed, Canceled);
   type Cleanup_State is (None, Released, Quarantined);
   type Context is record
      At_Phase : Phase;
      Money : Ledger;
      A_Result : Result;
      Cleanup : Cleanup_State;
      Deferred : Boolean;
      Closed, B_Latency, B_Cleanup : Word;
      Frequency, Previous, B_Parked, A_Before, Raw, B_After : Word;
   end record;
   S : Context;
   Halt : constant Word := 2;
   Passed : constant Word := 1;
   IRQ : constant Word := Word'Last;
   SVC : constant Word := 16#5600_0000#;
   Initial : constant Word := 2 ** 40;
   function Offset (P : Phase) return Word is
     (Word (Actor'Pos (Running (P))) * 272);

   procedure Start (Now, Frequency : Word)
     with Export, Convention => C, External_Name => "mux_start",
       Global => (Output => S),
       Post => S.At_Phase = Start_A and S.Money = (Initial, Initial, 0, 0);

   procedure Dispatch (ESR, Now : Word; F : in out Bank)
     with Export, Convention => C, External_Name => "mux_dispatch",
       Global => (In_Out => S),
       Post => (if F.Next not in Halt | Passed then F.Next = Offset (S.At_Phase))
         and (if S'Old.At_Phase in Compile_A | Cancel_A | Return_A | Notify_A | Cleanup_A then
                S.Money.B = S'Old.Money.B
                and F.Saved (Client_B) = F'Old.Saved (Client_B))
         and (if S'Old.At_Phase in Select_B | Compile_B | Return_B | Notify_B then
                S.Money.A = S'Old.Money.A and S.A_Result = S'Old.A_Result)
         and (if S'Old.At_Phase = Cancel_A and S.At_Phase = Notify_A then
                F'Old.Saved (Callback) (8) = 6
                and F'Old.Saved (Callback) (1) = 2
                and Has (Client_A, F'Old.Saved (Callback) (0), Cancel_Own)
                and S.A_Result = Canceled)
         and (if S'Old.At_Phase = Cleanup_A and F.Next /= Halt then
                S.Money.Held = 0 and S.A_Result = Canceled
                and S.Cleanup in Released | Quarantined)
         and (if S'Old.At_Phase in Compile_A | Cancel_A | Return_A | Notify_A | Cleanup_A then
                (for all R in 2 .. 33 =>
                   F.Saved (Mux) (R) = F'Old.Saved (Mux) (R)));
end Session;
