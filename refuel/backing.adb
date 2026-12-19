package body Backing with SPARK_Mode is
   procedure Control (S : in out State; Who : Sponsor; Sel, Key, Amount : Word;
                      OK : out Boolean) is
   begin
      OK := Allowed (S, Who, Sel, Key, Amount);
      if not OK then return; end if;
      case Lookup (Who, Sel) is
         when Fund_Child =>
            Issue (S.Funds (Who), Amount, OK);
            S.Owner := Who;
            S.Generation := S.Funds (Who).Epoch;
            S.Mode := Ready;
         when Run_Child =>
            S.Mode := Running;
         when Recall =>
            Revoke (S.Funds (Who), Key, OK);
            S.Generation := 0;
            S.Ticket := S.Ticket + 1;
            S.Mode := (if S.Mode = Completed or S.Ticket = 0 then Retired else Parked);
         when others => null;
      end case;
   end Control;

   procedure Stop (S : in out State; Elapsed : Word; Done : Boolean) is
      Payer : constant Sponsor := S.Owner;
   begin
      Charge (S.Funds (Payer), Direct, Elapsed);
      S.Mode := (if Done then Completed else Paused);
   end Stop;
end Backing;
