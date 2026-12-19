package body Quorum with SPARK_Mode is
   -- Controller slots 1..4 name individual workers. Slot 5 revokes
   -- the group's donation. No worker is given another worker's rights.
   Revoke_Slot : constant := 5;

   procedure Start (Now, Frequency : Word) is
      Unit : constant Word := Word'Min (Frequency / 20, C.Ticks'Last / 4);
   begin
      S.Book := ((C.Direct => Unit * 4, others => 0), 1, True, False);
      for A in Worker loop S.Parts (A) := (1, Unit); end loop;
      S.Running := Controller;
      S.Hz := Frequency;
      S.Previous := Now;
      S.Closed := 0;
      S.Remote_Key := 0;
   end Start;

   procedure Dispatch (ESR, Now : Word; F : in out Bank) is
      B : C.Book renames S.Book;
      Who : constant Actor := S.Running;
      R : Frame renames F.Saved (Who);
      Ctrl : Frame renames F.Saved (Controller);
      Key : constant Word := R (1);
      Id : constant Word := R (2);
      Op : constant Word := R (8);
      Elapsed : constant Word := Now - S.Previous;
      OK : Boolean;
   begin
      F.Next := Halt;
      F.Timer := Word'Last;
      F.Stats (15) := 0;
      if not C.Valid (B) or (ESR /= SVC and (ESR /= IRQ or Who not in Worker))
      then return; end if;
      S.Previous := Now;
      if Who in Worker then
         if ESR = SVC and Op /= 2 then return; end if;
         declare
            I : constant Natural := 3 + Actor'Pos (Who);
            P : Slice renames S.Parts (Who);
            Cost : constant Word := Word'Min (Elapsed, P.Left);
         begin
            Stop (B, P, (if ESR = IRQ then B.Epoch else Key), Elapsed, ESR = SVC, OK);
            if not OK then return; end if;
            F.Stats (I) := F.Stats (I) + Cost;
         end;
         -- Return the authenticated source, generation and one opaque word.
         Ctrl (0 .. 3) := ((if ESR = IRQ then 0 else R (0)), B.Epoch,
                           Actor'Pos (Who), (if ESR = IRQ then 2 else 1));
         if ESR = IRQ then F.Stats (11) := R (32); end if;
         S.Running := Controller;
      elsif Who /= Controller then
         return;
      elsif Op in 1 | 4 and Id in 1 .. 4 then
         declare
            A : constant Worker := Actor'Val (Id);
            P : Slice renames S.Parts (A);
            Limit : constant Word := R (3);
         begin
            R (0 .. 3) := (others => 0);
            if Runnable (B, P, Key) then
               if Op = 4 then
                  -- The second CPU in this fixture is wired to W4's ASID.
                  if A /= W4 then return; end if;
                  Reserve (B, P, Key, OK);
                  if not OK then return; end if;
                  S.Remote_Key := Key;
                  F.Stats (13 .. 15) := (Key, B.Left (C.Sibling), 1);
                  R (3) := 3;
               else
                  S.Running := A;
                  F.Saved (A) (1) := Key;
                  F.Timer := (if Limit = 0 then P.Left else Word'Min (P.Left, Limit));
               end if;
            end if;
         end;
      elsif Op = 5 then
         R (0 .. 1) := (0, 0);
         if Id = Revoke_Slot and C.Live (B, Key) then
            F.Stats (2) := B.Left (C.Root);
            C.Revoke (B, Key, OK);
            if not OK then return; end if;
            R (0 .. 1) := (1, B.Left (C.Sibling));
            S.Closed := Now;
            F.Stats (3) := B.Left (C.Root);
            F.Stats (12) := B.Left (C.Sibling);
            if B.Left (C.Sibling) > 0 then F.Stats (15) := 2; end if;
         end if;
      elsif Op = 8 and not B.Open then
         F.Stats (0 .. 1) := (S.Hz, B.Left (C.Spent));
         F.Stats (8 .. 10) := (R (0), R (1), Now - S.Closed);
         F.Stats (13) := B.Epoch;
         F.Stats (14) := B.Left (C.Root);
         if B.Left (C.Sibling) > 0 then
            F.Stats (15) := 3;
         else F.Next := Passed;
         end if;
         return;
      else return;
      end if;
      F.Next := Offset (S.Running);
   end Dispatch;

   procedure Acknowledge (Key, Elapsed, Stopped : Word; F : in out Bank) is
      OK : Boolean;
   begin
      F.Next := Halt;
      if not C.Valid (S.Book) or Key /= S.Remote_Key then return; end if;
      Settle (S.Book, Key, Elapsed, OK);
      if not OK then return; end if;
      F.Stats (1) := S.Book.Left (C.Spent);
      F.Stats (7) := Elapsed;
      F.Stats (11) := Stopped - S.Closed;
      F.Stats (14) := S.Book.Left (C.Root);
      F.Stats (15) := 0;
      F.Next := Passed;
   end Acknowledge;
end Quorum;
