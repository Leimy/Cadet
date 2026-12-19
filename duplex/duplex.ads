with Keel;
with Receipt; use Receipt;
package Duplex with SPARK_Mode is
   subtype Word is Keel.Word;
   use type Keel.Word;
   type Actor is (Bootstrap, Spare1, Spare2, Spare3, Spare4, Unused, Callback);
   type Frame is array (0 .. 33) of Word with Component_Size => 64;
   type Frames is array (Actor) of Frame;
   type Report is array (0 .. 15) of Word;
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
   type Owner_State is record
      Budget : Account;
      Started : Boolean;
      Hz : Word;
   end record;
   Owner : Owner_State;
   -- CPU 1 private execution context, disjoint from the caller's state.
   type Server_State is record
      Last : Word;
      Limit : Word range 0 .. 2 ** 31 - 1;
   end record;
   Server : Server_State := (0, 0);

   procedure Start (Now, Frequency : Word)
     with Global => (Output => Owner), Export, Convention => C,
       External_Name => "duplex_start", Post => Valid (Owner.Budget);

   procedure Dispatch (ESR, Now : Word; F : in out Bank)
     with Global => (In_Out => Owner), Export, Convention => C,
       External_Name => "duplex_dispatch",
       Post => (if Valid (Owner'Old.Budget) then Valid (Owner.Budget)
         and Total (Owner.Budget) = Total (Owner'Old.Budget))
         and (if Owner'Old.Started then Owner.Started)
         and (if not Owner'Old.Started and Owner.Started then
               F'Old.Saved (Bootstrap) (8) = 7 and F'Old.Saved (Bootstrap) (1) = 3);

   procedure Complete (Generation, Decision, Cost, Payload : Word; F : in out Bank)
     with Global => (In_Out => Owner), Export, Convention => C,
       External_Name => "duplex_complete",
       Post => (if Valid (Owner'Old.Budget) then Valid (Owner.Budget)
         and Total (Owner.Budget) = Total (Owner'Old.Budget))
         and (if F.Next = 0 then Owner.Budget.Held = 0
              and Owner.Budget.Wakes = Owner'Old.Budget.Wakes + 1
              and F.Saved (Bootstrap) (0) = (if Decision = 2 then Payload else 0));

   function Admit (Generation, Limit : Word) return Word
     with Side_Effects, Global => (In_Out => Server), Export, Convention => C,
       External_Name => "server_admit",
       Post => (if Admit'Result = 1 then Server.Last = Server'Old.Last + 1
                  and Server.Limit = Limit and Server'Old.Limit = 0
                else Server = Server'Old);
   function Stop (Generation, Elapsed : Word) return Word
     with Side_Effects, Global => (In_Out => Server), Export, Convention => C,
       External_Name => "server_stop",
       Post => (if Stop'Result /= Word'Last then
                 Server.Limit = 0 and Generation = Server.Last
                 and Stop'Result = Word'Min (Server'Old.Limit, Elapsed)
                else Server = Server'Old);
end Duplex;
