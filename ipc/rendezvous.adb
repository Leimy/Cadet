with Keel.In_Place;

package body Rendezvous with SPARK_Mode is
   procedure Transfer (S : in out Context; B : in out Bank) is
   begin
      if not Allowed (S, B) then
         if S.Owner = Client then
            B.Caller (0 .. 1) := (others => 0);
         else
            B.Service (0 .. 1) := (others => 0);
         end if;
      elsif S.Owner = Client then
         Keel.In_Place.Step (S, 0, Call, B.Caller (0));
         B.Service (0) := S.Message;
         B.Service (1) := Word (S.Ticket);
      else
         Keel.In_Place.Step (S, 0, Reply, B.Service (1));
         B.Caller (0) := B.Service (0);
         B.Caller (1) := Word (S.Ticket);
      end if;
   end Transfer;

   procedure Start (Now, Rounds : Word) is
   begin
      State := (0, Client, Initial, 0, 0);
      Previous := Now;
      Target := Rounds;
   end Start;

   procedure Dispatch (ESR, Now : Word; B : in out Bank) is
   begin
      --  One clock and one balance follow the current owner across both traps.
      Keel.In_Place.Step (State, 0, Charge, Now - Previous);
      Previous := Now;
      if State.Remaining = 0 then
         B.Next := Halt;
      elsif ESR = Syscall then
         Transfer (State, B);
         B.Next := Offset (State.Owner);
      elsif ESR = Finish and State.Owner = Client and B.Caller (0) = 16#CAFE#
        and Word (State.Ticket) = Target and State.Remaining < Initial
      then
         B.Next := Passed;
      else
         B.Next := Halt;
      end if;
   end Dispatch;
end Rendezvous;
