package body Chain with SPARK_Mode is
   procedure Step (S : in out Context; Op : Event; Arg, Elapsed : Word;
                   Accepted : out Boolean) is
   begin
      S.Remaining := S.Remaining - Word'Min (S.Remaining, Elapsed);
      Accepted := Permitted (S, Op, Arg);
      if not Accepted then
         return;
      elsif Op = Cancel then
         S.At_Phase := Idle;
         return;
      end if;
      case S.At_Phase is
         when Idle =>
            S.Root := S.Root + 2;
            S.At_Phase := Forwarding;
         when Forwarding => S.At_Phase := Working;
         when Working => S.At_Phase := Returning;
         when Returning => S.At_Phase := Idle;
      end case;
   end Step;
end Chain;
