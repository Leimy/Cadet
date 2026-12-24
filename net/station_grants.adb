package body Station_Grants with SPARK_Mode is
   procedure Apply (A : in out Account; Op, Charge, Amount : Word; OK : out Word) is
      Next : Account := A;
   begin
      OK := 0;
      if not Valid (A) or Op not in Boot .. Close then return; end if;
      if Op = Boot then
         Next.Lost := A.Lost + A.Held;
      else
         if A.Held = 0 or Charge > A.Held or (Op = Renew and Charge /= A.Held)
         then return; end if;
         Next.Spent := A.Spent + Charge;
      end if;
      Next.Held := 0;
      if Op /= Close then
         if Amount not in 1 .. Quantum then return; end if;
         Next.Held := Amount;
         Next.Count := A.Count + 1;
         --  Reuse refunded time before authorizing additional funding.
         Next.Funded := Word'Max (A.Funded, Next.Spent + Next.Lost + Amount);
      end if;
      if Valid (Next) then
         A := Next;
         OK := 1;
      end if;
   end Apply;
end Station_Grants;
