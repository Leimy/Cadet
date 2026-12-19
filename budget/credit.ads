with Keel; use Keel;

--  One root with two independent grants. The first may be subdivided once.
--  All balances are in virtual counter ticks. Keep each within TVAL range.
package Credit with Pure, SPARK_Mode is
   subtype Ticks is Word range 0 .. 2 ** 31 - 1;
   type Account is (Root, Direct, Nested, Sibling, Spent);
   subtype Borrower is Account range Direct .. Sibling;
   type Balances is array (Account) of Ticks;
   type Book is record
      Left : Balances;
      Epoch : Word;
      Open, Forwarded : Boolean;
   end record;

   function Total (B : Book) return Word is
     (B.Left (Root) + B.Left (Direct) + B.Left (Nested) +
      B.Left (Sibling) + B.Left (Spent));
   function Outstanding (B : Book) return Word is
     (B.Left (Direct) + B.Left (Nested));
   function Valid (B : Book) return Boolean is
     (Total (B) <= Ticks'Last
      and (if B.Open then B.Epoch /= 0 else Outstanding (B) = 0 and not B.Forwarded)
      and (if not B.Forwarded then B.Left (Nested) = 0));
   function Live (B : Book; Seen : Word) return Boolean is
     (B.Open and B.Epoch = Seen and Seen /= 0);
   function Active (B : Book) return Borrower is
     (if B.Forwarded then Nested else Direct);

   procedure Issue (B : in out Book; Amount : Word; OK : out Boolean)
     with Global => null, Pre => Valid (B),
       Post => Valid (B) and Total (B) = Total (B'Old)
         and OK = (not B'Old.Open and B'Old.Epoch /= 0
                   and Amount in 1 .. B'Old.Left (Root))
         and (if OK then
                Live (B, B'Old.Epoch) and not B.Forwarded
                and B.Left (Direct) = Amount
                and B.Left (Root) = B'Old.Left (Root) - Amount
                and B.Left (Sibling) = B'Old.Left (Sibling)
                and B.Left (Spent) = B'Old.Left (Spent)
              else B = B'Old);

   procedure Delegate (B : in out Book; Seen, Amount : Word; OK : out Boolean)
     with Global => null, Pre => Valid (B),
       Post => Valid (B) and Total (B) = Total (B'Old)
         and OK = (Live (B'Old, Seen) and not B'Old.Forwarded
                   and Amount in 1 .. B'Old.Left (Direct))
         and (if OK then
                Live (B, Seen) and B.Forwarded and B.Left (Nested) = Amount
                and B.Left (Direct) = B'Old.Left (Direct) - Amount
                and Outstanding (B) = Outstanding (B'Old)
                and B.Left (Root) = B'Old.Left (Root)
                and B.Left (Sibling) = B'Old.Left (Sibling)
                and B.Left (Spent) = B'Old.Left (Spent)
              else B = B'Old);

   procedure Charge (B : in out Book; From : Borrower; Elapsed : Word)
     with Global => null, Pre => Valid (B),
       Post => Valid (B) and Total (B) = Total (B'Old)
         and B.Open = B'Old.Open and B.Epoch = B'Old.Epoch
         and B.Forwarded = B'Old.Forwarded
         and B.Left (From) = B'Old.Left (From) - Word'Min (B'Old.Left (From), Elapsed)
         and B.Left (Spent) = B'Old.Left (Spent) + Word'Min (B'Old.Left (From), Elapsed)
         and (for all K in Root .. Sibling =>
                (if K /= From then B.Left (K) = B'Old.Left (K)));

   --  The owner CPU calls this only after stopping and charging the runner.
   --  Epoch zero retires the group on counter exhaustion.
   procedure Revoke (B : in out Book; Seen : Word; OK : out Boolean)
     with Global => null, Pre => Valid (B),
       Post => Valid (B) and Total (B) = Total (B'Old)
         and OK = Live (B'Old, Seen) and not Live (B, Seen)
         and (if OK then
                not B.Open and not B.Forwarded and Outstanding (B) = 0
                and B.Epoch = B'Old.Epoch + 1
                and B.Left (Root) = B'Old.Left (Root) + Outstanding (B'Old)
                and B.Left (Spent) = B'Old.Left (Spent)
                and B.Left (Sibling) = B'Old.Left (Sibling)
              else B = B'Old);
end Credit;
