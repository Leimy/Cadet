with Keel; use Keel;
with Chain;
with Credit;
with Backing;

package Relay with SPARK_Mode is
   type Role is (Client, Mux, Compiler, Patron, Agent);
   type Frame is array (0 .. 33) of Word with Component_Size => 64;
   type Frames is array (Role) of Frame;
   type Telemetry is array (0 .. 15) of Word;
   type Bank is record
      Saved : Frames;
      Next, Timer : Word;
      Stats : Telemetry;
   end record with Convention => C;
   for Bank use record
      Saved at 0 range 0 .. 10879;
      Next at 1360 range 0 .. 63;
      Timer at 1368 range 0 .. 63;
      Stats at 1376 range 0 .. 1023;
   end record;
   type Context is record
      IPC : Chain.Context;
      Link : Backing.State;
      Who : Role;
      Hz, Previous, Called, Parked, Frozen, Grant : Word;
   end record;
   S : Context;
   Snapshot : Frame := (others => 0);
   SVC : constant Word := 16#5600_0000#;
   IRQ : constant Word := Word'Last;
   Halt : constant Word := 2;
   Passed : constant Word := 1;
   use type Chain.Phase, Chain.Context, Chain.Right, Backing.Phase, Credit.Book;
   -- Fixture grant scoped to this client's single outstanding call.
   Agent_Grants : constant Chain.Slots :=
     (2 => Chain.Cancel_Own, others => Chain.Empty);

   -- Reply authority comes from the blocked call, independent of the payer.
   function May_Reply (IPC : Chain.Context; Who : Role; Ticket : Word)
     return Boolean is
     (((Who = Compiler and IPC.At_Phase = Chain.Working)
       or (Who = Mux and IPC.At_Phase = Chain.Returning))
      and Chain.Permitted (IPC, Chain.Reply, Ticket));

   procedure Start (Now, Frequency : Word)
     with Export, Convention => C, External_Name => "relay_start",
       Global => (Output => S), Post => Backing.Valid (S.Link);

   procedure Step (ESR, Now : Word; F : in out Bank)
     with Export, Convention => C, External_Name => "relay_dispatch",
       Global => (In_Out => (S, Snapshot)),
       Post => (if Backing.Valid (S'Old.Link) then Backing.Valid (S.Link))
         and (if S'Old.Who in Patron | Agent then
                F.Saved (Compiler) = F'Old.Saved (Compiler)
                and F.Saved (Mux) = F'Old.Saved (Mux)
                and S.Link.Funds (Backing.Parent) = S'Old.Link.Funds (Backing.Parent)
                and S.Link.Funds (Backing.Patron).Left (Credit.Spent) =
                    S'Old.Link.Funds (Backing.Patron).Left (Credit.Spent))
         and (if S'Old.Who = Patron then
                S.IPC = S'Old.IPC and F.Saved (Client) = F'Old.Saved (Client))
         and (if S'Old.Who /= Mux then S.IPC.Remaining = S'Old.IPC.Remaining)
         and (if F.Next = 544 then S.IPC.At_Phase = Chain.Working
                and S.Link.Mode = Backing.Running)
         and (if S'Old.IPC.At_Phase = Chain.Working and S.IPC.At_Phase = Chain.Returning
              then S'Old.Who = Compiler
                and May_Reply (S'Old.IPC, Compiler, F'Old.Saved (Compiler) (1)));
end Relay;
