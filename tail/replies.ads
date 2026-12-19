with Keel; use Keel;

-- Serialized by the dispatcher. One outstanding synchronous call per client.
package Replies with Pure, SPARK_Mode is
   type Actor is (Client_A, Mux, Compiler, Client_B, Callback_A);
   type Caller is (A, B);
   type Right is (Empty, Call_Mux, Tail_Compiler, Cancel_A);
   subtype Slot is Word range 1 .. 8;
   type Slots is array (Slot) of Right;
   Grants : constant array (Actor) of Slots :=
     (Client_A | Client_B => (1 => Call_Mux, others => Empty),
      Mux => (1 => Tail_Compiler, others => Empty),
      Callback_A => (2 => Cancel_A, others => Empty),
      Compiler => (others => Empty));
   function Has (Who : Actor; Id : Word; R : Right) return Boolean is
     (Id in Slot and then Grants (Who) (Id) = R);

   type Status is (Vacant, At_Mux, At_Compiler, Replied, Canceled);
   type Cell is record
      Ticket : Word;
      State  : Status;
   end record;
   type Table is array (Caller) of Cell;
   Initial : constant Table := ((0, Vacant), (1, Vacant));
   function Index (Key : Word) return Caller is (if Key mod 2 = 0 then A else B);
   function Other (C : Caller) return Caller is (if C = A then B else A);

   -- The low bit identifies the caller. Retire the cell before wrap.
   procedure Open (T : in out Table; C : Caller; Id : Word; OK : out Boolean)
     with Global => null,
       Post => T (Other (C)) = T'Old (Other (C))
         and OK = (T'Old (C).State in Vacant | Replied | Canceled
                   and T'Old (C).Ticket <= Word'Last - 2
                   and Index (T'Old (C).Ticket) = C
                   and Has ((if C = A then Client_A else Client_B), Id, Call_Mux))
         and (if OK then T (C) = (T'Old (C).Ticket + 2, At_Mux)
                and Index (T (C).Ticket) = C and T (C).Ticket > T'Old (C).Ticket
              else T = T'Old);

   type Action is (Tail_Call, Reply, Cancel);
   function Allowed (R : Cell; Who : Actor; Op : Action; Key, Id : Word)
                     return Boolean is
     (R.Ticket = Key and then
      (case Op is
         when Tail_Call => Who = Mux and R.State = At_Mux and Has (Who, Id, Tail_Compiler),
         when Reply => (Who = Mux and R.State = At_Mux)
                       or (Who = Compiler and R.State = At_Compiler),
         when Cancel => R.State in At_Mux | At_Compiler
                        and Index (Key) = A and Has (Who, Id, Cancel_A)));

   procedure Apply (T : in out Table; Who : Actor; Op : Action;
                    Key, Id : Word; OK : out Boolean)
     with Global => null,
       Post => OK = Allowed (T'Old (Index (Key)), Who, Op, Key, Id)
         and (if T'Old (Index (Key)).State in Canceled | Replied
                  or T'Old (Index (Key)).Ticket /= Key then not OK and T = T'Old)
         and (if OK and Op = Tail_Call then
                 not Allowed (T (Index (Key)), Mux, Reply, Key, 0)
                 and Allowed (T (Index (Key)), Compiler, Reply, Key, 0))
         and (if OK and Op = Cancel then Index (Key) = A and Who = Callback_A)
         and T (Other (Index (Key))) = T'Old (Other (Index (Key)))
         and (if OK then T (Index (Key)) =
                 (Key, (case Op is
                          when Tail_Call => At_Compiler,
                          when Reply => Replied,
                          when Cancel => Canceled))
              else T = T'Old);
end Replies;
