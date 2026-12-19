package body Receipt with SPARK_Mode is
   procedure Lend (A : in out Account; Amount : Word; OK : out Boolean) is
   begin
      OK := A.Held = 0 and A.Key < Ticket'Last and Amount in 1 .. A.Available;
      if OK then
         A.Key := A.Key + 1;
         A.Available := A.Available - Amount;
         A.Held := Amount;
      end if;
   end Lend;

   procedure Collect (A : in out Account; Generation : Word; Won : Outcome;
                      Cost, Payload : Word; Value : out Word; OK : out Boolean) is
   begin
      OK := A.Held > 0 and Generation = A.Key and Cost <= A.Held and Won /= Pending;
      Value := 0;
      if OK then
         A.Available := A.Available + (A.Held - Cost);
         A.Held := 0;
         A.Spent := A.Spent + Cost;
         A.Wakes := A.Wakes + 1;
         if Won = Replied then Value := Payload; end if;
      end if;
   end Collect;
end Receipt;
