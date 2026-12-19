package body Duplex with SPARK_Mode is
   Halt : constant := 2;
   Passed : constant := 1;
   On_Callback : constant := 6 * 272;

   procedure Start (Now, Frequency : Word) is
      pragma Unreferenced (Now);
   begin
      Owner.Budget := (0, Word'Min (Frequency * 10, Ticks'Last), 0, 0, 0);
      Owner.Started := False;
      Owner.Hz := Frequency;
   end Start;

   procedure Dispatch (ESR, Now : Word; F : in out Bank) is
      pragma Unreferenced (Now);
      A : Account renames Owner.Budget;
      R : Frame renames F.Saved (Bootstrap);
      K : Frame renames F.Saved (Callback);
      Previous : constant Word := F.Next;
      OK : Boolean;
   begin
      F.Timer := Word'Last;
      F.Next := Halt;
      F.Stats (15) := 0;
      if not Valid (A) or ESR /= 16#5600_0000# then return; end if;
      if Previous = On_Callback then
         -- A separate continuation holds the cancellation selector.
         if K (8) /= 5 or K (2) /= 2 or K (1) /= A.Key or A.Held = 0 then return; end if;
         F.Stats (15) := 3;
      elsif Previous = 0 and A.Held = 0 then
         if R (8) = 7 then
            -- Slot 3 activates one preprovisioned server, with no direct
            -- access to registers, page tables or another actor's grants.
            R (0) := 0;
            if R (1) = 3 and not Owner.Started then
               Owner.Started := True;
               F.Stats (15) := 1;
               R (0) := 1;
            end if;
            F.Next := 0;
         elsif Owner.Started and R (8) = 1 and R (1) = 1 then
            Lend (A, Owner.Hz / 20, OK);
            if not OK then return; end if;
            K (1) := A.Key;
            F.Stats (0 .. 2) := (A.Key, R (0), A.Held);
            F.Stats (15) := 2;
            F.Next := On_Callback;
         elsif Owner.Started and R (8) = 8 and R (0) = A.Wakes then
            F.Stats (0 .. 6) := (Owner.Hz, Total (A), A.Key, A.Spent,
                                 A.Available, A.Wakes, Owner.Hz / 20);
            F.Next := Passed;
         end if;
      end if;
   end Dispatch;

   procedure Complete (Generation, Decision, Cost, Payload : Word; F : in out Bank) is
      A : Account renames Owner.Budget;
      Won : constant Outcome := (if Decision = 2 then Replied else Canceled);
      OK : Boolean;
      Value, Ignored : Word;
      I : Natural;
   begin
      F.Next := Halt;
      if not Valid (A) or Decision not in 1 .. 2 or A.Held = 0 then return; end if;
      -- Inject a stale report while the new reservation is live.
      Collect (A, A.Key - 1, Won, Cost, Payload, Ignored, OK);
      if OK then return; end if;
      F.Stats (12) := F.Stats (12) + 1;
      Collect (A, Generation, Won, Cost, Payload, Value, OK);
      if not OK then return; end if;
      -- A second report for the same generation must be inert.
      Collect (A, Generation, Won, Cost, Payload, Ignored, OK);
      if OK then return; end if;
      F.Stats (11) := F.Stats (11) + 1;
      case Generation mod 4 is
         when 1 => if Won /= Canceled then return; end if; I := 7;
         when 2 => if Won /= Replied then return; end if; I := 8;
         when others => I := (if Won = Canceled then 9 else 10);
      end case;
      F.Stats (I) := F.Stats (I) + 1;
      F.Saved (Bootstrap) (0 .. 2) := (Value, Generation, Decision);
      F.Next := 0;
   end Complete;

   function Admit (Generation, Limit : Word) return Word is
   begin
      if Server.Limit /= 0 or Server.Last >= Ticket'Last or Generation /= Server.Last + 1
        or Limit not in 1 .. 2 ** 31 - 1 then return 0; end if;
      Server := (Generation, Limit);
      return 1;
   end Admit;

   function Stop (Generation, Elapsed : Word) return Word is
      Cost : constant Word := Word'Min (Server.Limit, Elapsed);
   begin
      if Generation /= Server.Last or Server.Limit = 0 then return Word'Last; end if;
      Server.Limit := 0;
      return Cost;
   end Stop;
end Duplex;
