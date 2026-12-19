package body Keel with SPARK_Mode is
   function Step (S : Context; Here : CPU; Op : Operation;
                  Arg : Word) return Context is
      Next : Context := S;
   begin
      if Here /= S.Home then
         return S;
      end if;

      case Op is
         when Call =>
            if S.Owner = Client and S.Remaining /= 0 and S.Ticket /= Call_Id'Last then
               Next.Owner := Server;
               Next.Ticket := S.Ticket + 1;
               Next.Message := Arg;
            end if;
         when Charge =>
            Next.Remaining := S.Remaining - Word'Min (Arg, S.Remaining);
         when Reply | Cancel =>
            if S.Owner = Server and Arg = Word (S.Ticket) then
               Next.Owner := Client;
            end if;
      end case;
      return Next;
   end Step;
end Keel;
