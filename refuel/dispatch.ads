with Keel; use Keel;
with Credit; use Credit;
with Backing; use Backing;

package Dispatch with SPARK_Mode is
   type Frame is array (0 .. 33) of Word with Component_Size => 64;
   type Frames is array (Actor) of Frame;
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

   -- Only the harness fixes which sponsor gets a turn at the controls.
   type Turn is range 0 .. 6;
   Order : constant array (Turn) of Sponsor :=
     (Parent, Outsider, Patron, Rival, Parent, Patron, Rival);
   type Context is record
      Link : State;
      Who : Actor;
      Stage : Turn;
      Frequency, Previous, Refusals : Word;
   end record;
   S : Context;
   -- Diagnostic copy. Never used to restore a frame.
   Snapshot : Frame := (others => 0);
   SVC : constant Word := 16#5600_0000#;
   IRQ : constant Word := Word'Last;
   Halt : constant Word := 2;
   Passed : constant Word := 1;

   procedure Start (Now, Frequency : Word)
     with Export, Convention => C, External_Name => "refuel_start",
       Global => (Output => S), Post => Valid (S.Link);

   procedure Step (ESR, Now : Word; F : in out Bank)
     with Export, Convention => C, External_Name => "refuel_dispatch",
       Global => (In_Out => (S, Snapshot)),
       Post => F.Saved (Child) = F'Old.Saved (Child)
         and (if Valid (S'Old.Link) then Valid (S.Link))
         and (if F.Next = 1088 then
                S.Who = Child and S.Link.Mode = Running
                and S'Old.Who = S.Link.Owner
                and F.Timer in 1 .. S.Link.Funds (S.Link.Owner).Left (Direct));
end Dispatch;
