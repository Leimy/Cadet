with Keel; use Keel;

--  EL1 fixture. A and B call the mux. The mux can call the supervisor or
--  launch a one-shot job. Only the supervisor can attach its own fund.
package Transport with SPARK_Mode is
   type Actor is (A, B, Mux, Supervisor, Job);
   subtype Client is Actor range A .. B;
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

   type Counters is record
      Ordinary, Admitted, Denied, Cleanups, Runs, Stops, Reserved : Word;
   end record;
   type Totals is array (Client) of Counters;
   type Context is record
      Running : Actor;
      Origin : Client;
      Parent : Actor range Mux .. Supervisor;
      Previous, Frequency, Fund, Limit, Entry_PC, Stack : Word;
      Count : Totals;
   end record;
   S : Context;
   SVC : constant Word := 16#5600_0000#;
   IRQ : constant Word := Word'Last;
   Halt : constant Word := 2;
   Passed : constant Word := 1;

   type Right is (None, To_Mux, To_Supervisor, Run_Donated, Run_Own);
   subtype Slot is Word range 1 .. 8;
   type Slots is array (Slot) of Right;
   Grants : constant array (Actor) of Slots :=
     (A | B => (1 | 2 => To_Mux, others => None),
      Mux => (1 => To_Supervisor, 2 => Run_Donated, others => None),
      Supervisor => (1 => Run_Own, others => None),
      Job => (others => None));

   procedure Start (Now, Frequency, PC, Stack : Word)
     with Export, Convention => C, External_Name => "transport_start",
       Global => (Output => S);

   procedure Dispatch (ESR, Now : Word; F : in out Bank)
     with Export, Convention => C, External_Name => "transport_dispatch",
       Global => (In_Out => S),
       Post => S.Fund <= S'Old.Fund
         and (if S.Fund < S'Old.Fund then
                S'Old.Running = Supervisor and S.Running = Job
                and S.Parent = Supervisor and S.Limit > 0
                and S.Fund = S'Old.Fund - S.Limit)
         and (if S'Old.Running /= Supervisor then S.Fund = S'Old.Fund)
         and (if S'Old.Origin = A then S.Count (B) = S'Old.Count (B)
              else S.Count (A) = S'Old.Count (A))
         and (if S'Old.Running in Client and F.Next = 544 then
                S.Origin = S'Old.Origin and S.Origin = S'Old.Running
                and F.Saved (Mux) (2) = Word (Client'Pos (S.Origin)) + 1)
         and (if F.Next = 816 and S'Old.Running = Mux then
                F.Saved (Supervisor) (2) = Word (Client'Pos (S'Old.Origin)) + 1);
end Transport;
