package body Handoff with SPARK_Mode is
   procedure Start (Now, Rounds : Word) is
   begin
      State := (Idle, 0, Initial);
      Previous := Now;
      Target := Rounds;
      Armed := 0;
      Manual := False;
   end Start;

   procedure Restart (F : out Frame; At_Entry : Launch)
     with Relaxed_Initialization => F,
       Post => F'Initialized and then (F (31) = At_Entry.SP and F (32) = At_Entry.PC
       and F (33) = 16#340# and (for all I in 0 .. 30 => F (I) = 0))
   is
   begin
      for R in 0 .. 30 loop
         F (R) := 0;
         pragma Loop_Invariant
           (for all I in 0 .. R => F (I)'Initialized and then F (I) = 0);
      end loop;
      F (31) := At_Entry.SP;
      F (32) := At_Entry.PC;
      F (33) := 16#340#;
   end Restart;

   procedure Dispatch (ESR, Now : Word; B : in out Bank) is
      From : constant Actor := Owner (State.At_Phase);
      In_Handler : constant Boolean := B.Next = Control_Offset;
      Old_Phase : constant Phase := State.At_Phase;
      Arg : Word := B.Saved (From) (1);
      Op : Chain.Event := Invalid;
      OK : Boolean;
      Dest : Actor;
   begin
      B.Timer := 0;
      if Requests_Cancel (B, ESR, Armed, Manual) then
         Op := Cancel;
         Arg := Armed;
      elsif ESR = Syscall and not In_Handler then
         case B.Saved (From) (8) is
            when 1 => Op := Call;
            when 2 => Op := Reply;
            when others => null;
         end case;
      end if;

      Chain.Step (State, Op, Arg, Now - Previous, OK);
      Previous := Now;
      Dest := Owner (State.At_Phase);
      B.Next := Offset (Dest);
      if State.Remaining = 0 then
         B.Next := Halt;
      elsif ESR = Finish and From = Chain.Client and State.Root = 2 * Target
        and B.Saved (From) (0) = 16#CAFE# and State.Remaining < Initial
      then
         B.Next := Passed;
      elsif Op = Cancel and OK then
         Armed := 0;
         B.Timer := 2;
         B.Saved (Chain.Client) (0 .. 1) := ((if Manual then 2 else 1), 0);
         Manual := False;
         -- Only disposable, stateless workers may be restarted this way.
         Restart (B.Saved (Mux), B.Entry_Points (Mux));
         Restart (B.Saved (Compiler), B.Entry_Points (Compiler));
      elsif ESR = Timer_IRQ then
         if Manual and Armed /= 0 and Armed = State.Root and Old_Phase /= Idle then
            Restart (B.Control, B.Handler);
            B.Control (0) := Armed;
            B.Next := Control_Offset;
         end if;
      elsif ESR /= Syscall then
         B.Next := Halt;
      elsif In_Handler then
         B.Control (0 .. 1) := (0, 0);
         B.Next := Control_Offset;
      elsif not OK then
         B.Saved (From) (0 .. 1) := (0, 0);
      else
         if Old_Phase = Idle and B.Saved (From) (2) in 1 .. 2 then
            Manual := B.Saved (From) (2) = 2;
            Armed := State.Root;
            B.Timer := 1;
         elsif State.At_Phase = Idle and Armed /= 0 then
            Armed := 0;
            Manual := False;
            B.Timer := 2;
         end if;
         B.Saved (Dest) (0) := B.Saved (From) (0);
         B.Saved (Dest) (1) :=
           (if Old_Phase = Forwarding or Old_Phase = Working
            then State.Root + 1 else State.Root);
      end if;
   end Dispatch;
end Handoff;
