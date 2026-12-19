with Keel; use Keel;
with Credit;

-- One serialized call record. The current holder alone can reply, forward,
-- or draw on the direct grant. No per-forward grant or parent link.
package Donation with Pure, SPARK_Mode is
   -- Frame order from mux/entry.S. Callback shares the client's ASID.
   type Actor is (Client, Compiler, Mux, Optimizer, Generator, Unused, Callback);
   subtype Server is Actor range Compiler .. Generator;
   type Right is (None, Call_Mux, To_Compiler, To_Optimizer, To_Generator, Cancel_Own);
   subtype Slot is Word range 1 .. 8;
   type Slots is array (Slot) of Right;
   Grants : constant array (Actor) of Slots :=
     (Client => (1 => Call_Mux, others => None),
      Mux => (1 => To_Compiler, others => None),
      Compiler => (1 => To_Optimizer, others => None),
      Optimizer => (1 => To_Generator, others => None),
      Callback => (2 => Cancel_Own, others => None),
      others => (others => None));
   function Has (Who : Actor; Id : Word; R : Right) return Boolean is
     (Id in Slot and then Grants (Who) (Id) = R);

   type Phase is (Idle, Active, Replied, Canceled);
   type Context is record
      Funds : Credit.Book;
      Holder : Actor;
      State : Phase;
   end record;
   use type Credit.Book;
   function Holds (D : Context; Who : Actor; Key : Word) return Boolean is
     (D.State = Active and D.Holder = Who and Who in Server
      and Credit.Live (D.Funds, Key));
   function Can_Run (D : Context; Who : Actor; Key : Word) return Boolean is
     (Holds (D, Who, Key) and D.Funds.Left (Credit.Direct) > 0);

   function Destination (Who : Actor; Id : Word) return Actor is
     (if Has (Who, Id, To_Compiler) then Compiler
      elsif Has (Who, Id, To_Optimizer) then Optimizer
      elsif Has (Who, Id, To_Generator) then Generator
      else Unused);

   procedure Forward (D : in out Context; Who : Actor; Key, Id : Word; OK : out Boolean)
     with Global => null,
       Post => (OK = (Can_Run (D'Old, Who, Key) and Destination (Who, Id) in Server
                     and Destination (Who, Id) /= Who))
         and (if OK then D = (D'Old.Funds, Destination (Who, Id), Active)
                and not Holds (D, Who, Key) and Can_Run (D, D.Holder, Key)
              else D = D'Old);

   procedure Charge (D : in out Context; Who : Actor; Key, Ticks : Word)
     with Global => null, Pre => Credit.Valid (D.Funds),
       Post => Credit.Valid (D.Funds) and Credit.Total (D.Funds) = Credit.Total (D'Old.Funds)
         and D.Holder = D'Old.Holder and D.State = D'Old.State
         and D.Funds.Epoch = D'Old.Funds.Epoch
         and (if not Can_Run (D'Old, Who, Key) then D = D'Old
              else D.Funds.Left (Credit.Direct) = D'Old.Funds.Left (Credit.Direct)
                 - Word'Min (Ticks, D'Old.Funds.Left (Credit.Direct)));

   type Operation is (Reply, Cancel);
   function Allowed (D : Context; Who : Actor; Op : Operation; Key, Id : Word)
                     return Boolean is
     (case Op is
         when Reply => Holds (D, Who, Key),
         when Cancel => Has (Who, Id, Cancel_Own) and D.State = Active
                         and Credit.Live (D.Funds, Key));

   procedure Close (D : in out Context; Who : Actor; Op : Operation;
                    Key, Id : Word; OK : out Boolean)
     with Global => null, Pre => Credit.Valid (D.Funds),
       Post => OK = Allowed (D'Old, Who, Op, Key, Id)
         and Credit.Valid (D.Funds) and Credit.Total (D.Funds) = Credit.Total (D'Old.Funds)
         and (if OK then D.State = (if Op = Reply then Replied else Canceled)
                and D.Holder = Client and not Credit.Live (D.Funds, Key)
                and D.Funds.Epoch = Key + 1 and Credit.Outstanding (D.Funds) = 0
                and D.Funds.Left (Credit.Spent) = D'Old.Funds.Left (Credit.Spent)
                and D.Funds.Left (Credit.Root) = D'Old.Funds.Left (Credit.Root)
                  + Credit.Outstanding (D'Old.Funds)
                and (for all A in Actor => not Holds (D, A, Key))
              else D = D'Old);
end Donation;
