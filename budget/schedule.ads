with Keel; use Keel;
with Credit; use Credit;

package Schedule with SPARK_Mode is
   type Actor is (Parent, Child, Grandchild, Peer, Replacement);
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

   type Right is (None, Split, Run, Recall, Run_Peer, Forward, Yield_CPU, Inspect, Finish, Run_Once);
   subtype Slot is Word range 1 .. 8;
   type Slots is array (Slot) of Right;
   Grants : constant array (Actor) of Slots :=
     (Parent => (1 => Split, 2 => Run, 3 => Recall, 4 => Run_Peer,
                 5 => Inspect, 6 => Finish, 7 => Run_Once, others => None),
      Child => (1 => Forward, others => None),
      Grandchild => (others => None),
      Peer | Replacement => (1 => Yield_CPU, others => None));

   -- A branch attachment belongs to an actor. The caller's epoch argument
   -- is a stale-request check. Knowing the current number grants no rights.
   type Attachments is array (Actor) of Word;
   type Context is record
      Money : Book;
      Running : Actor;
      Seen : Attachments;
      Frequency, Previous, Slice, Armed : Word;
      Issued, Forwarded, At_Stop, Unused, Downstream, Refund : Word;
      Peer_Before, Peer_After, Interrupts, Raw, Returned : Word;
   end record;
   S : Context;
   SVC : constant Word := 16#5600_0000#;
   IRQ : constant Word := Word'Last;
   Halt : constant Word := 2;
   Passed : constant Word := 1;
   function Offset (Who : Actor) return Word is (Word (Actor'Pos (Who)) * 272);
   function Eligible (C : Context; Who : Actor) return Boolean is
     (case Who is
         when Parent => True,
         when Peer => C.Money.Left (Sibling) > 0,
         when others =>
            Live (C.Money, C.Seen (Who))
            and (C.Money.Forwarded = (Who = Grandchild))
            and C.Money.Left (Active (C.Money)) > 0);

   procedure Start (Now, Frequency : Word)
     with Export, Convention => C, External_Name => "budget_start",
       Global => (Output => S), Post => Valid (S.Money);

   procedure Dispatch (ESR, Now : Word; F : in out Bank)
     with Export, Convention => C, External_Name => "budget_dispatch",
       Global => (In_Out => S),
       Post => (if Valid (S'Old.Money) then
                  Valid (S.Money) and Total (S.Money) = Total (S'Old.Money))
         and (if F.Next not in Halt | Passed then
                F.Next = Offset (S.Running) and Eligible (S, S.Running))
         and (if S.Armed /= 0 and S.Armed /= S'Old.Armed then
                S'Old.Running = Parent and F'Old.Saved (Parent) (1) = 7
                and S.Armed = S.Money.Epoch)
         and (if S.Money.Epoch /= S'Old.Money.Epoch then
                S.Running = Parent
                and ((S'Old.Running = Parent and F'Old.Saved (Parent) (1) = 3)
                     or (S'Old.Running in Child | Grandchild | Replacement
                         and S'Old.Armed = S'Old.Money.Epoch and S'Old.Armed /= 0))
                and S.Money.Left (Sibling) = S'Old.Money.Left (Sibling)
                and not S.Money.Open);
end Schedule;
