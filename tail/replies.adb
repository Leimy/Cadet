package body Replies with SPARK_Mode is
   procedure Open (T : in out Table; C : Caller; Id : Word; OK : out Boolean) is
      R : Cell renames T (C);
   begin
      OK := R.State in Vacant | Replied | Canceled
        and R.Ticket <= Word'Last - 2 and Index (R.Ticket) = C
        and Has ((if C = A then Client_A else Client_B), Id, Call_Mux);
      if OK then R := (R.Ticket + 2, At_Mux); end if;
   end Open;

   procedure Apply (T : in out Table; Who : Actor; Op : Action;
                    Key, Id : Word; OK : out Boolean) is
      R : Cell renames T (Index (Key));
   begin
      OK := Allowed (R, Who, Op, Key, Id);
      if OK then
         R.State := (case Op is
                        when Tail_Call => At_Compiler,
                        when Reply => Replied,
                        when Cancel => Canceled);
      end if;
   end Apply;
end Replies;
