package body Schedule with SPARK_Mode is
   procedure Start (Now, Frequency : Word) is
      Unit : constant Word := Word'Min (Frequency / 50, Ticks'Last / 5);
   begin
      -- The parent has a separate control budget. This book contains
      -- only the delegable pool, with one independent sibling pre-funded.
      S.Money := ((Root => 4 * Unit, Sibling => Unit, others => 0), 1, False, False);
      S.Running := Parent;
      S.Seen := (others => 0);
      S.Frequency := Frequency;
      S.Previous := Now;
      S.Slice := 0;
      S.Armed := 0;
      S.Issued := 0;
      S.Forwarded := 0;
      S.At_Stop := 0;
      S.Unused := 0;
      S.Downstream := 0;
      S.Refund := 0;
      S.Peer_Before := 0;
      S.Peer_After := 0;
      S.Interrupts := 0;
      S.Raw := 0;
      S.Returned := 0;
   end Start;

   procedure Dispatch (ESR, Now : Word; F : in out Bank) is
      Who : constant Actor := S.Running;
      R : Frame renames F.Saved (Who);
      Cap : constant Right :=
        (if R (1) in Slot then Grants (Who) (R (1)) else None);
      Seen : constant Word := R (2);
      Delta_T : constant Word := Now - S.Previous;
      B : Book renames S.Money;
      Payer : constant Borrower := (if Who = Peer then Sibling else Active (B));
      Target : Actor := Who;
      OK : Boolean := False;
      Before : Word;
      Close : Boolean := False;
      Key : Word := Seen;
   begin
      F.Next := Halt;
      F.Timer := Word'Last;
      if not Valid (B) or not Eligible (S, Who)
        or (ESR /= SVC and ESR /= IRQ) or (Who = Parent and ESR = IRQ)
      then return; end if;
      S.Previous := Now;

      -- On this CPU exception entry has stopped the runner. Settle its
      -- elapsed interval before any user decision or handle invalidation.
      if Who /= Parent then
         Charge (B, Payer, Delta_T);
         -- Failed invocations and forwarding cannot restart the timer.
         S.Slice := S.Slice - Word'Min (S.Slice, Delta_T);
         if Who in Child | Grandchild then
            S.Raw := S.Raw + Delta_T;
         end if;
      end if;

      if ESR = IRQ or (Who /= Parent and (B.Left (Payer) = 0 or S.Slice = 0)) then
         if ESR = IRQ then S.Interrupts := S.Interrupts + 1; end if;
         Target := Parent;
         F.Saved (Parent) (0) := 1;
         F.Saved (Parent) (1) := B.Left (Payer);
         if S.Armed /= 0 and Who /= Peer then
            Close := True;
            Key := S.Armed;
         end if;
      else
         case Cap is
            when Inspect =>
               OK := True;
               R (1) := S.Frequency;
            when Split =>
               -- Two successive incarnations, with different recipients.
               if B.Epoch in 1 .. 2 then
                  Issue (B, R (0), OK);
                  if OK then
                     declare
                        Dest : constant Actor := (if B.Epoch = 1 then Child else Replacement);
                     begin
                        S.Seen (Dest) := B.Epoch;
                        F.Saved (Dest) (2 .. 3) := (B.Epoch, S.Frequency);
                     end;
                     if B.Epoch = 1 then S.Issued := R (0); end if;
                     R (1) := B.Epoch;
                  end if;
               end if;
            when Run | Run_Once =>
               if R (0) <= Word (Actor'Pos (Actor'Last)) and R (3) > 0 then
                  declare
                     Dest : constant Actor := Actor'Val (R (0));
                  begin
                     if Dest in Child | Grandchild | Replacement
                       and Seen = S.Seen (Dest) and Eligible (S, Dest)
                     then
                        Target := Dest;
                        S.Slice := R (3);
                        S.Armed := (if Cap = Run_Once then Seen else 0);
                     end if;
                  end;
               end if;
            when Forward =>
               if Seen = S.Seen (Who) then
                  Delegate (B, Seen, R (0), OK);
                  if OK then
                     S.Forwarded := R (0);
                     S.Seen (Grandchild) := Seen;
                     Target := Grandchild;
                  end if;
               end if;
            when Recall =>
               Close := True;
            when Run_Peer =>
               if Eligible (S, Peer) then
                  Target := Peer;
                  S.Slice := B.Left (Sibling);
               end if;
            when Yield_CPU =>
               Target := Parent;
               F.Saved (Parent) (0) := 1;
               F.Saved (Parent) (1) := R (0);
            when Finish =>
               if B.Epoch = 2 and B.Open and not B.Forwarded
                 and S.Seen (Replacement) = 2 and S.Peer_After = S.Peer_Before
               then
                  F.Stats := (S.Frequency, S.Issued, S.Forwarded, S.At_Stop,
                              S.Unused, S.Downstream, S.Refund, S.Peer_Before,
                              S.Peer_After, S.Interrupts, S.Raw, S.Returned,
                              B.Left (Spent), B.Left (Sibling), B.Left (Direct),
                              B.Left (Root));
                  F.Next := Passed;
               end if;
               return;
            when None => null;
         end case;
         if Target = Who then R (0) := Boolean'Pos (OK); end if;
      end if;

      -- Explicit recall and preauthorized expiry share the same commit.
      if Close then
         Before := B.Left (Root);
         if Live (B, Key) then
            S.Peer_Before := B.Left (Sibling);
            S.At_Stop := B.Left (Spent);
            S.Unused := B.Left (Direct);
            S.Downstream := B.Left (Nested);
         end if;
         Revoke (B, Key, OK);
         F.Saved (Parent) (0) := Boolean'Pos (OK);
         if OK then
            S.Peer_After := B.Left (Sibling);
            S.Returned := B.Left (Root);
            S.Refund := B.Left (Root) - Before;
            F.Saved (Parent) (1) := S.Refund;
         end if;
      end if;
      if Target = Parent then S.Armed := 0; end if;
      if not Eligible (S, Target) then return; end if;
      if Target /= Parent then
         F.Timer := Word'Min (S.Slice,
             B.Left (if Target = Peer then Sibling else Active (B)));
         if F.Timer = 0 then return; end if;
      end if;
      S.Running := Target;
      F.Next := Offset (Target);
   end Dispatch;
end Schedule;
