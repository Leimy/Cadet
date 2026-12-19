with Keel;
with Donation; use Donation;
with Credit;

package Pipeline with SPARK_Mode is
   subtype Word is Keel.Word;
   use type Keel.Word;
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

   -- All depth counters and stage samples are test telemetry.
   type Fixture is record
      Call : Context;
      Running : Actor;
      Hz, Previous, Mode, Grant, Finished, Control, Extra : Word;
   end record;
   S : Fixture;
   Halt : constant := 2;
   Passed : constant := 1;
   SVC : constant Word := 16#5600_0000#;
   IRQ : constant Word := Word'Last;
   function Offset (Who : Actor) return Word is (Word (Actor'Pos (Who)) * 272);

   procedure Start (Now, Frequency : Word)
     with Export, Convention => C, External_Name => "pipeline_start",
       Global => (Output => S),
       Post => S.Running = Client and Credit.Valid (S.Call.Funds);

   procedure Dispatch (ESR, Now : Word; F : in out Bank)
     with Export, Convention => C, External_Name => "pipeline_dispatch",
       Global => (In_Out => S),
       Post => (if F.Next not in Halt | Passed then F.Next = Offset (S.Running))
         and (if Credit.Valid (S'Old.Call.Funds) then
                Credit.Valid (S.Call.Funds)
                and Credit.Total (S.Call.Funds) = Credit.Total (S'Old.Call.Funds))
         and (if S'Old.Call.State in Replied | Canceled then S.Call = S'Old.Call)
         and (if S'Old.Running = Callback and S'Old.Call.State = Active
                 and S.Call.State = Canceled then
                F.Next = Offset (Client) and S.Running = Client
                and F.Saved (Client) (0) = 1 and F.Saved (Client) (1) = 0
                and S.Call.Funds.Left (Credit.Spent) = S'Old.Call.Funds.Left (Credit.Spent)
                and (for all A in Server => F.Saved (A) = F'Old.Saved (A)));
end Pipeline;
