package body Keel.In_Place with SPARK_Mode is
   procedure Step (S : in out Context; Here : CPU; Op : Operation; Arg : Word) is
   begin
      if Here /= S.Home then
         return;
      end if;

      case Op is
         when Call =>
            if S.Owner = Client and S.Remaining /= 0 and S.Ticket /= Call_Id'Last then
               S.Owner := Server;
               S.Ticket := S.Ticket + 1;
               S.Message := Arg;
            end if;
         when Charge =>
            S.Remaining := S.Remaining - Word'Min (Arg, S.Remaining);
         when Reply | Cancel =>
            if S.Owner = Server and Arg = Word (S.Ticket) then
               S.Owner := Client;
            end if;
      end case;
   end Step;
end Keel.In_Place;
