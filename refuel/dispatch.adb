package body Dispatch with SPARK_Mode is
   procedure Start (Now, Frequency : Word) is
      Unit : constant Word := Word'Min (Frequency / 50, Ticks'Last / 4);
   begin
      for I in Sponsor loop
         S.Link.Funds (I) :=
           ((Root => (case I is
                         when Parent => 3 * Unit, when Patron => 4 * Unit,
                         when others => Unit), others => 0), 1, False, False);
      end loop;
      S.Link.Mode := Parked;
      S.Link.Owner := Parent;
      S.Link.Generation := 0;
      S.Link.Ticket := 1;
      S.Who := Parent;
      S.Stage := 0;
      S.Frequency := Frequency;
      S.Previous := Now;
      S.Refusals := 0;
   end Start;

   procedure Step (ESR, Now : Word; F : in out Bank) is
      Who : constant Actor := S.Who;
      L : State renames S.Link;
      C : Frame renames F.Saved (Child);
      Elapsed : constant Word := Now - S.Previous;
      OK : Boolean;
   begin
      F.Next := Halt;
      F.Timer := Word'Last;
      if not Valid (L) or (ESR /= SVC and ESR /= IRQ)
        or (Who = Child) /= (L.Mode = Running)
      then return; end if;
      S.Previous := Now;
      if Who = Child then
         if ESR = SVC and C (0) /= 16#cafe# then return; end if;
         Stop (L, Elapsed, ESR = SVC);
         if L.Owner = Parent then
            if ESR /= IRQ or C (24) = 0 then return; end if;
            for I in Frame'Range loop
               Snapshot (I) := C (I);
            end loop;
            F.Stats (9) := C (32);
            F.Stats (11) := C (24);
            F.Stats (13) := C (31);
         else
            -- X24 is the child's loop accumulator. Its private stack and
            -- register canaries must survive both address-space switches.
            if L.Owner /= Patron or C (24) <= Snapshot (24)
              or C (31) /= Snapshot (31) or C (19) /= Snapshot (19)
              or C (2) /= Snapshot (2) or C (3) /= Snapshot (3)
              or C (30) /= Snapshot (30)
            then return; end if;
            F.Stats (12) := C (24);
            F.Stats (14) := Boolean'Pos (ESR = SVC);
         end if;
         S.Who := L.Owner;
         F.Saved (L.Owner) (0) := 1;
         F.Saved (L.Owner) (1) := Boolean'Pos (ESR = SVC);
      else
         if ESR /= SVC or Who /= Order (S.Stage) then return; end if;
         declare
            R : Frame renames F.Saved (Who);
            Cap : constant Right := Lookup (Who, R (1));
            Amount : constant Word := R (0);
            Key : constant Word := R (2);
            Before : constant Word := L.Funds (Who).Left (Root);
         begin
            case Cap is
               when Pass =>
                  if S.Stage = Turn'Last then return; end if;
                  S.Stage := S.Stage + 1;
                  S.Who := Order (S.Stage);
               when Inspect =>
                  R (0) := S.Frequency;
                  R (1) := L.Ticket;
               when Report =>
                  if S.Stage /= Turn'Last or Bound (L) then return; end if;
                  F.Stats (0) := S.Frequency;
                  F.Stats (2) := L.Funds (Parent).Left (Spent);
                  F.Stats (3) := L.Funds (Parent).Left (Root);
                  F.Stats (6) := L.Funds (Patron).Left (Spent);
                  F.Stats (7) := L.Funds (Patron).Left (Root);
                  F.Stats (15) := S.Refusals;
                  F.Next := Passed;
                  return;
               when others =>
                  Control (L, Who, R (1), Key, Amount, OK);
                  R (0) := Boolean'Pos (OK);
                  if not OK then
                     S.Refusals := S.Refusals + 1;
                  elsif Cap = Fund_Child then
                     R (1) := L.Generation;
                     F.Stats (if Who = Parent then 1 else 5) := Amount;
                  elsif Cap = Recall then
                     R (1) := L.Ticket;
                     F.Stats (if Who = Parent then 4 else 8) :=
                       L.Funds (Who).Left (Root) - Before;
                  elsif Cap = Run_Child then
                     if Who = Patron then
                        for I in Frame'Range loop
                           if C (I) /= Snapshot (I) then return; end if;
                        end loop;
                        F.Stats (10) := C (32);
                     end if;
                     F.Timer := Word'Min (Amount, L.Funds (Who).Left (Direct));
                     S.Who := Child;
                  end if;
            end case;
         end;
      end if;
      F.Next := Word (Actor'Pos (S.Who)) * 272;
   end Step;
end Dispatch;
