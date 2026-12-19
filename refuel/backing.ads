with Keel; use Keel;
with Credit; use Credit;

--  Execution state lives elsewhere. Sponsorship never edits a register.
package Backing with Pure, SPARK_Mode is
   type Actor is (Parent, Patron, Rival, Outsider, Child);
   subtype Sponsor is Actor range Parent .. Outsider;
   type Books is array (Sponsor) of Book;
   type Phase is (Parked, Ready, Running, Paused, Completed, Retired);
   type State is record
      Funds : Books;
      Mode : Phase;
      Owner : Sponsor;
      Generation, Ticket : Word;
   end record;

   type Right is (None, Fund_Child, Run_Child, Recall, Pass, Inspect, Report);
   subtype Slot is Word range 1 .. 8;
   type Slots is array (Slot) of Right;
   Grants : constant array (Sponsor) of Slots :=
     (Parent | Patron | Rival =>
        (1 => Fund_Child, 2 => Run_Child, 3 => Recall, 4 => Pass,
         5 => Inspect, 6 => Report, others => None),
      Outsider => (4 => Pass, 5 => Inspect, others => None));
   function Lookup (Who : Sponsor; Sel : Word) return Right is
     (if Sel in Slot then Grants (Who) (Sel) else None);

   function Bound (S : State) return Boolean is (S.Mode not in Parked | Retired);
   function Valid (S : State) return Boolean is
     ((for all I in Sponsor =>
          Valid (S.Funds (I)) and not S.Funds (I).Forwarded
          and S.Funds (I).Open = (Bound (S) and I = S.Owner))
      and (if Bound (S) then Live (S.Funds (S.Owner), S.Generation)
           else S.Generation = 0)
      and (if S.Mode = Running then S.Funds (S.Owner).Left (Direct) > 0)
      and (if S.Mode /= Retired then S.Ticket /= 0));

   function Allowed (S : State; Who : Sponsor; Sel, Key, Amount : Word)
     return Boolean is
     (case Lookup (Who, Sel) is
         when Fund_Child =>
            S.Mode = Parked and Key = S.Ticket and S.Funds (Who).Epoch /= 0
            and Amount in 1 .. S.Funds (Who).Left (Root),
         when Run_Child =>
            S.Mode in Ready | Paused and S.Owner = Who and Key = S.Generation
            and S.Funds (Who).Left (Direct) > 0 and Amount > 0,
         when Recall =>
            S.Mode in Ready | Paused | Completed and S.Owner = Who and Key = S.Generation,
         when others => False);

   procedure Control (S : in out State; Who : Sponsor; Sel, Key, Amount : Word;
                      OK : out Boolean)
     with Global => null, Pre => Valid (S),
       Post => Valid (S) and (OK = Allowed (S'Old, Who, Sel, Key, Amount))
         and (if not OK then S = S'Old)
         and Total (S.Funds (Who)) = Total (S'Old.Funds (Who))
         and S.Funds (Who).Left (Spent) = S'Old.Funds (Who).Left (Spent)
         and (for all I in Sponsor => (if I /= Who then S.Funds (I) = S'Old.Funds (I)))
         and (if OK then
                (case Lookup (Who, Sel) is
                   when Fund_Child =>
                      S.Mode = Ready and S.Owner = Who and S.Generation = S'Old.Funds (Who).Epoch
                      and S.Funds (Who).Left (Direct) = Amount and S.Ticket = S'Old.Ticket,
                   when Run_Child =>
                      S.Mode = Running and S.Owner = Who and S.Funds = S'Old.Funds,
                   when Recall =>
                      not Bound (S) and S.Ticket = S'Old.Ticket + 1
                      and S.Funds (Who).Left (Root) =
                        S'Old.Funds (Who).Left (Root) + S'Old.Funds (Who).Left (Direct)
                      and (S.Mode = Retired) = (S'Old.Mode = Completed or S.Ticket = 0),
                   when others => False));

   procedure Stop (S : in out State; Elapsed : Word; Done : Boolean)
     with Global => null, Pre => Valid (S) and S.Mode = Running,
       Post => Valid (S) and S.Mode = (if Done then Completed else Paused)
         and S.Owner = S'Old.Owner and S.Generation = S'Old.Generation
         and S.Ticket = S'Old.Ticket
         and (for all I in Sponsor => (if I /= S'Old.Owner then S.Funds (I) = S'Old.Funds (I)))
         and Total (S.Funds (S.Owner)) = Total (S'Old.Funds (S'Old.Owner))
         and S.Funds (S.Owner).Left (Spent) = S'Old.Funds (S'Old.Owner).Left (Spent)
             + Word'Min (Elapsed, S'Old.Funds (S'Old.Owner).Left (Direct));
end Backing;
