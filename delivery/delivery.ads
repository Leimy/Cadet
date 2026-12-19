with Backing;
with Keel; use Keel;
with Relay;
with Chain;
with Credit;

-- Extension of Relay from the instant the compiler's reply is accepted.
package Delivery with SPARK_Mode is
   type Phase is (Nested_Call, Original, Waiting, Sponsored, Answered);
   type Context is record
      Mode : Phase;
      Budget : Credit.Book;
      Result, Control_Ticks, Parked_At, Waited, Stops, Resumes : Word;
      Last_PC, Resume_PC, Compiles, Delivered : Word;
   end record;
   D : Context;
   Saved : Relay.Frame := (others => 0);
   use type Backing.State;
   -- Byte offsets in Relay.Bank used by five.inc for the next ERET.
   Mux_Frame      : constant := 272;
   Compiler_Frame : constant := 544;
   Agent_Frame    : constant := 1088;
   use type Chain.Phase, Chain.Context, Relay.Frame, Relay.Role, Chain.Right;

   -- This slot is preauthorized for the pending return on this one mux.
   Fund_Slot : constant := 3;
   function Can_Close (IPC : Chain.Context; Who : Relay.Role;
                       Op, Arg, Key : Word) return Boolean is
     (IPC.At_Phase = Chain.Returning and then IPC.Remaining = 0
      and then ((Who = Relay.Mux and then Op = 2 and then Arg = IPC.Root)
         or else (Who = Relay.Agent and then Op = 5 and then Key = IPC.Root
                  and then Arg in Chain.Slot
                  and then Relay.Agent_Grants (Arg) = Chain.Cancel_Own)));

   -- The mux's original reserve is empty. Authority and execution credit
   -- for this operation come from the separately scheduled actor.
   procedure Close (IPC : in out Chain.Context; Who : Relay.Role;
                    Op, Arg, Key : Word; OK : out Boolean)
     with Global => null,
       Post => (OK = Can_Close (IPC'Old, Who, Op, Arg, Key))
         and (if OK then IPC = (Chain.Idle, IPC'Old.Root, 0) else IPC = IPC'Old);

   procedure Start (Now, Frequency : Word)
     with Export, Convention => C, External_Name => "delivery_start",
       Global => (Output => (D, Relay.S)), Post => Credit.Valid (D.Budget);

   procedure Step (ESR, Now : Word; F : in out Relay.Bank)
     with Export, Convention => C, External_Name => "delivery_dispatch",
       Global => (In_Out => (D, Saved, Relay.S, Relay.Snapshot)),
       Post => (if Credit.Valid (D'Old.Budget) then Credit.Valid (D.Budget)
                  and Credit.Total (D.Budget) = Credit.Total (D'Old.Budget))
         and (if D'Old.Mode /= Nested_Call then
                F.Next /= Compiler_Frame and Relay.S.Link = Relay.S'Old.Link
                and D.Compiles = D'Old.Compiles
                and D.Result = D'Old.Result
                and F.Saved (Relay.Compiler) = F'Old.Saved (Relay.Compiler))
         and (if D'Old.Mode = Waiting then
                F.Saved (Relay.Mux) = F'Old.Saved (Relay.Mux)
                and (if D.Mode /= Answered then
                       F.Saved (Relay.Client) = F'Old.Saved (Relay.Client))
                and Relay.S.IPC.Remaining = Relay.S'Old.IPC.Remaining
                and D.Budget.Left (Credit.Spent) = D'Old.Budget.Left (Credit.Spent))
         and (if D'Old.Mode = Waiting and D.Mode = Sponsored then
                Relay.S.IPC = Relay.S'Old.IPC and Relay.S.Who = Relay.Mux
                and D.Budget.Open and F.Timer > 0)
         and (if D'Old.Mode /= Answered and D.Mode = Answered then
                Relay.S.Who = Relay.Client and Relay.S.IPC.At_Phase = Chain.Idle
                and not D.Budget.Open);
end Delivery;
