package body Transport with SPARK_Mode is
   procedure Start (Now, Frequency, PC, Stack : Word) is
   begin
      S := (A, A, Mux, Now, Frequency, Frequency / 50, 0, PC, Stack,
            (others => (others => 0)));
   end Start;

   procedure Dispatch (ESR, Now : Word; F : in out Bank) is
      Who : constant Actor := S.Running;
      Badge : constant Word := Word (Client'Pos (S.Origin)) + 1;
      R : Frame renames F.Saved (Who);
      Op : constant Word := R (8);
      Cap : constant Right :=
        (if R (3) in Slot then Grants (Who) (R (3)) else None);
      Elapsed : constant Word := Now - S.Previous;
      Root : constant Client := S.Origin;
      C : Counters renames S.Count (Root);
      Target : Actor;
   begin
      F.Next := Halt;
      F.Timer := 0;
      S.Previous := Now;
      if Who in Client and Who /= Root then return; end if;
      --  Supervision, admission and refused calls all run on donated time.
      --  A supervisor job has already been charged its full grant.
      if Who /= Job or S.Parent /= Supervisor then
         if C.Ordinary >= 2 ** 40 or else Elapsed >= 2 ** 40 - C.Ordinary then
            C.Ordinary := 2 ** 40;
            return;
         end if;
         C.Ordinary := C.Ordinary + Elapsed;
      end if;
      if ESR /= SVC and (ESR /= IRQ or Who /= Job) then return; end if;

      if Who = Job then
         Target := S.Parent;
         F.Timer := Word'Last;
         if ESR = IRQ or Elapsed >= S.Limit then
            F.Saved (Target) (0) := 0;
            if Target = Supervisor then C.Stops := C.Stops + 1; end if;
         elsif Op = 2 then
            F.Saved (Target) (0) := R (0);
         else
            return;
         end if;
      elsif Op = 1 then
         case Cap is
            when To_Mux | To_Supervisor =>
               Target := (if Cap = To_Mux then Mux else Supervisor);
               F.Saved (Target) (0 .. 2) := (R (0), R (1), Badge);
               F.Saved (Target) (4) := S.Frequency;
            when Run_Donated | Run_Own =>
               -- X4 asks for ticks. A one-shot grant cannot be reused.
               if R (4) = 0 or R (4) > 2 ** 31 - 1
                 or (Cap = Run_Own and R (4) > S.Fund)
               then
                  R (0) := 0;
                  Target := Who;
               else
                  if Cap = Run_Own then
                     S.Fund := S.Fund - R (4);
                     C.Reserved := C.Reserved + R (4);
                     C.Runs := C.Runs + 1;
                     S.Parent := Supervisor;
                  else
                     C.Cleanups := C.Cleanups + 1;
                     S.Parent := Mux;
                  end if;
                  Target := Job;
                  S.Limit := R (4);
                  F.Timer := S.Limit;
                  F.Saved (Job) (0 .. 2) := (R (0), R (1), Badge);
                  F.Saved (Job) (31 .. 33) := (S.Stack, S.Entry_PC, 16#340#);
               end if;
            when None =>
               R (0) := 0;
               Target := Who;
         end case;
      elsif Op = 2 and Who in Mux | Supervisor then
         Target := (if Who = Mux then S.Origin else Mux);
         F.Saved (Target) (0 .. 1) := R (0 .. 1);
      elsif Op = 3 and Who in Client then
         -- Test harness only. Record the two client reports and finish.
         C.Admitted := R (0);
         C.Denied := R (1);
         if Who = A then
            S.Origin := B;
            Target := B;
         else
            F.Stats := (S.Frequency, S.Fund,
                        S.Count (A).Admitted, S.Count (A).Denied,
                        S.Count (A).Cleanups, S.Count (A).Runs, S.Count (A).Stops,
                        S.Count (A).Reserved, S.Count (A).Ordinary,
                        C.Admitted, C.Denied, C.Cleanups, C.Runs, C.Stops,
                        C.Reserved, C.Ordinary);
            F.Next := Passed;
            return;
         end if;
      else
         return;
      end if;
      S.Running := Target;
      F.Next := Word (Actor'Pos (Target)) * 272;
   end Dispatch;
end Transport;
