with Keel; use Keel;

package Chain with SPARK_Mode, Pure is
   type Phase is (Idle, Forwarding, Working, Returning);
   type Actor is (Client, Mux, Compiler);
   function Owner (P : Phase) return Actor is
     (case P is
         when Idle => Client,
         when Forwarding | Returning => Mux,
         when Working => Compiler);

   --  Only one balance exists. Root is the outer ticket, Root + 1 the inner.
   type Context is record
      At_Phase : Phase;
      Root, Remaining : Word;
   end record;
   --  Eight fixed slots per actor. The client callback shares the client table.
   type Right is (Empty, Call_Mux, Call_Compiler, Cancel_Own);
   subtype Slot is Word range 1 .. 8;
   type Slots is array (Slot) of Right;
   type Tables is array (Actor) of Slots;
   Grants : constant Tables :=
     (Client => (1 => Call_Mux, 2 => Cancel_Own, others => Empty),
      Mux => (1 => Call_Compiler, others => Empty),
      Compiler => (others => Empty));
   function Has (Who : Actor; Id : Word; R : Right) return Boolean is
     (Id in Slot and then Grants (Who) (Id) = R);

   type Event is (Call, Reply, Cancel, Invalid);
   function Permitted (S : Context; Op : Event; Arg : Word) return Boolean is
     (S.Remaining /= 0 and then
       (case Op is
           when Call =>
             (S.At_Phase = Idle and S.Root <= Word'Last - 3
              and Has (Client, Arg, Call_Mux))
             or (S.At_Phase = Forwarding and Has (Mux, Arg, Call_Compiler)),
           when Reply =>
             (S.At_Phase = Working and Arg = S.Root + 1)
             or (S.At_Phase = Returning and Arg = S.Root),
           when Cancel => S.At_Phase /= Idle and Arg = S.Root,
           when Invalid => False));

   procedure Step (S : in out Context; Op : Event; Arg, Elapsed : Word;
                   Accepted : out Boolean)
     with Global => null,
       Post =>
         S.Remaining = S'Old.Remaining - Word'Min (S'Old.Remaining, Elapsed)
         and Accepted = (Elapsed < S'Old.Remaining and Permitted (S'Old, Op, Arg))
         and S.Root = (if Accepted and Op = Call and S'Old.At_Phase = Idle
                       then S'Old.Root + 2 else S'Old.Root)
         and S.At_Phase =
           (if not Accepted then S'Old.At_Phase
            elsif Op = Cancel then Idle
            else (case S'Old.At_Phase is
                    when Idle => Forwarding,
                    when Forwarding => Working,
                    when Working => Returning,
                    when Returning => Idle));
end Chain;
