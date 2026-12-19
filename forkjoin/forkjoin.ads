with Keel;
with Group_Budget; use Group_Budget;

package Forkjoin with SPARK_Mode is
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

   type Fixture is record
      Job : Group;
      Parts : Children;
      Running, Interrupted : Actor;
      Hz, Previous, Mode, Target, Finished, Control, Extra : Word;
      Starting : Boolean;
   end record;
   S : Fixture;
   Halt : constant := 2;
   Passed : constant := 1;
   SVC : constant Word := 16#5600_0000#;
   IRQ : constant Word := Word'Last;
   function Offset (Who : Actor) return Word is (Word (Actor'Pos (Who)) * 272);

   procedure Start (Now, Frequency : Word)
     with Export, Convention => C, External_Name => "forkjoin_start",
       Global => (Output => S),
       Post => S.Running = Client and C.Valid (S.Job.Funds);

   procedure Dispatch (ESR, Now : Word; F : in out Bank)
     with Export, Convention => C, External_Name => "forkjoin_dispatch",
       Global => (In_Out => S),
       Post => (if F.Next not in Halt | Passed then F.Next = Offset (S.Running))
         and (if C.Valid (S'Old.Job.Funds) then C.Valid (S.Job.Funds))
         and (if S'Old.Job.State = Active then
                 C.Total (S.Job.Funds) = C.Total (S'Old.Job.Funds))
         and (if S'Old.Job.State in Joined | Canceled then
                 S.Job = S'Old.Job and S.Parts = S'Old.Parts)
         and (if S'Old.Running = Callback and S'Old.Job.State = Active then
                S.Parts = S'Old.Parts
                and (for all A in Worker => F.Saved (A) = F'Old.Saved (A))
                and (if S.Job.State = Canceled then
                       F.Next = Offset (Client) and S.Running = Client
                       and F.Saved (Client) (0) = 1 and F.Saved (Client) (1) = 0
                       and (for all A in Worker =>
                              not Live (S.Job, S.Parts (A), S'Old.Job.Funds.Epoch))));
end Forkjoin;
