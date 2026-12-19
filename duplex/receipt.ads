with Keel; use Keel;

-- Single writer on CPU 0. A remote stop report settles a reservation
-- independently of which side won the race to answer the caller.
package Receipt with Pure, SPARK_Mode is
   type Outcome is (Pending, Canceled, Replied);
   subtype Ticks is Word range 0 .. 2 ** 48 - 1;
   subtype Ticket is Word range 0 .. 2 ** 62 - 1;
   type Account is record
      Key : Ticket;
      Available, Held, Spent : Ticks;
      Wakes : Word;
   end record;
   function Total (A : Account) return Word is (A.Available + A.Held + A.Spent);
   function Valid (A : Account) return Boolean is
     (Total (A) <= Ticks'Last
      and A.Wakes + (if A.Held = 0 then 0 else 1) = A.Key
      and A.Wakes <= Ticket'Last);

   procedure Lend (A : in out Account; Amount : Word; OK : out Boolean)
     with Global => null, Pre => Valid (A),
       Post => Valid (A) and Total (A) = Total (A'Old)
         and (OK = (A'Old.Held = 0 and A'Old.Key < Ticket'Last
                    and Amount in 1 .. A'Old.Available))
         and (if OK then A = (A'Old.Key + 1, A'Old.Available - Amount,
                         Amount, A'Old.Spent, A'Old.Wakes) else A = A'Old);

   -- Called only with the result of the hardware arbitration and an
   -- acquire-read of CPU 1's stop report. Only a winning reply carries data.
   procedure Collect (A : in out Account; Generation : Word; Won : Outcome;
                      Cost, Payload : Word; Value : out Word; OK : out Boolean)
     with Global => null, Pre => Valid (A),
       Post => Valid (A) and Total (A) = Total (A'Old)
         and (OK = (A'Old.Held > 0 and Generation = A'Old.Key
                    and Cost <= A'Old.Held and Won /= Pending))
         and (if OK then A = (A'Old.Key, A'Old.Available + (A'Old.Held - Cost),
                         0, A'Old.Spent + Cost, A'Old.Wakes + 1)
                     and Value = (if Won = Replied then Payload else 0)
              else A = A'Old and Value = 0);
end Receipt;
