package body Forkjoin with SPARK_Mode is
   procedure Start (Now, Frequency : Word) is
   begin
      for K in C.Account loop S.Job.Funds.Left (K) := 0; end loop;
      S.Job.Funds.Epoch := 1;
      S.Job.Funds.Open := False;
      S.Job.Funds.Forwarded := False;
      S.Job.Width := 0;
      S.Job.Done := 0;
      S.Job.State := Idle;
      for A in Worker loop S.Parts (A) := (0, 0, False, 0); end loop;
      S.Running := Client;
      S.Interrupted := Unused;
      S.Hz := Frequency;
      S.Previous := Now;
      S.Mode := 0;
      S.Target := 0;
      S.Finished := 0;
      S.Control := 0;
      S.Extra := 0;
      S.Starting := True;
   end Start;

   procedure Dispatch (ESR, Now : Word; F : in out Bank) is
      G : Group renames S.Job;
      L : C.Book renames G.Funds;
      Who : constant Actor := S.Running;
      R : Frame renames F.Saved (Who);
      Data : constant Word := R (0);
      Key : constant Word := R (1);
      Id : constant Word := R (2);
      Op : constant Word := R (8);
      Elapsed : constant Word := Now - S.Previous;
      Unit : constant Word := S.Hz / 40;
      OK : Boolean;
   begin
      F.Next := Halt;
      F.Timer := Word'Last;
      if not C.Valid (L) or (ESR /= SVC and (ESR /= IRQ or Who not in Worker))
      then return; end if;
      S.Previous := Now;

      if G.State in Joined | Canceled then
         if Who = Client and Op = 8 then
            if (G.State = Canceled and (Data /= 1 or Key /= 0
                or R (2) /= 0 or R (3) /= 0 or R (4) /= 0 or R (5) /= 0))
              or (G.State = Joined and Key /= L.Epoch - 1) then return; end if;
            F.Stats (10 .. 11) := (Data, Now - S.Finished);
            -- Adversarial probes run only after the client acknowledged.
            if S.Mode = 1 and G.State = Canceled and S.Interrupted in Worker then
               S.Running := S.Interrupted;
               F.Next := Offset (S.Running);
               return;
            elsif S.Mode = 2 and G.State = Joined then
               F.Saved (Callback) (1) := L.Epoch - 1;
               S.Running := Callback;
               F.Next := Offset (Callback);
               return;
            end if;
         elsif ESR = SVC and (Who in Worker or Who = Callback) then
            S.Extra := S.Extra + Elapsed;
            if Op = 2 and Who in Worker then
               Charge (G, S.Parts (Who), Key, Elapsed);
               Complete (G, S.Parts (Who), Key, Data, OK);
            elsif Op = 5 and Who = Callback then
               Cancel (G, Who, Key, Id, OK);
            elsif Op = 8 then
               OK := False;
            else return;
            end if;
            if OK then return; end if;
            if Op /= 8 then
               R (0 .. 1) := (0, 0);
               F.Next := Offset (Who);
               return;
            end if;
         else return;
         end if;
         if L.Open or C.Outstanding (L) /= 0 then return; end if;
         F.Stats (0 .. 2) := (S.Hz, Unit * G.Width, L.Left (C.Spent));
         F.Stats (4 .. 5) := (L.Left (C.Root), G.Done);
         F.Stats (12) := S.Control;
         F.Stats (14 .. 15) := (S.Extra, L.Epoch);
         F.Next := Passed;
         return;
      end if;

      case Who is
         when Client =>
            if G.State /= Idle or Op /= 1 or not Has (Who, Id, Fork)
              or R (3) not in 1 .. 4 or Unit not in 1 .. C.Ticks'Last / 4
            then return; end if;
            G.Width := R (3);
            S.Mode := R (4);
            S.Target := R (5);
            R (2 .. 5) := (others => 0);
            L := ((C.Root => Unit * G.Width, others => 0), 1, False, False);
            C.Issue (L, Unit * G.Width, OK);
            if not OK then return; end if;
            G.State := Active;
            for A in Worker loop
               exit when Actor'Pos (A) > G.Width;
               S.Parts (A) := (L.Epoch, Unit, False, 0);
               F.Saved (A) (0 .. 2) := (Data, L.Epoch, Actor'Pos (A));
            end loop;
            S.Running := W1;

         when Worker =>
            declare
               P : Slice renames S.Parts (Who);
               I : constant Natural := 5 + Actor'Pos (Who);
            begin
               if not Can_Run (G, P, L.Epoch) then return; end if;
               F.Stats (I) := F.Stats (I) + Word'Min (Elapsed, P.Left);
               Charge (G, P, L.Epoch, Elapsed);
               if ESR = IRQ then
                  S.Interrupted := Who;
                  F.Stats (3) := L.Left (C.Root);
                  F.Stats (13) := R (32);
                  F.Saved (Callback) (1) := L.Epoch;
                  S.Running := Callback;
               elsif Op = 4 and S.Starting then
                  -- Start all children before letting any child finish.
                  if Actor'Pos (Who) < G.Width and Who /= W4 then
                     S.Running := Actor'Succ (Who);
                  else
                     S.Starting := False;
                  end if;
               elsif Op = 2 and not S.Starting then
                  Complete (G, P, Key, Data, OK);
                  if not OK then return; end if;
                  if G.State = Joined then
                     -- Only the winning join publishes the result vector.
                     F.Saved (Client) (0 .. 1) := (0, Key);
                     for A in Worker loop
                        F.Saved (Client) (1 + Actor'Pos (A)) := S.Parts (A).Result;
                     end loop;
                     F.Stats (3) := L.Left (C.Root);
                     S.Finished := Now;
                     S.Running := Client;
                  elsif Who /= W1 then
                     S.Running := Actor'Pred (Who);
                  else return;
                  end if;
               else return;
               end if;
            end;

         when Callback =>
            if Op /= 5 then return; end if;
            S.Control := S.Control + Elapsed;
            Cancel (G, Who, Key, Id, OK);
            if OK then
               F.Saved (Client) (0 .. 1) := (1, 0);
               S.Finished := Now;
               S.Running := Client;
            else
               R (0 .. 1) := (0, 0);
            end if;
         when Unused => return;
      end case;
      if S.Running in Worker then
         if not Can_Run (G, S.Parts (S.Running), L.Epoch) then return; end if;
         F.Timer := S.Parts (S.Running).Left;
         if not S.Starting and G.Done = S.Target then
            F.Timer := Word'Min (F.Timer, S.Hz / 500);
         end if;
      end if;
      F.Next := Offset (S.Running);
   end Dispatch;
end Forkjoin;
