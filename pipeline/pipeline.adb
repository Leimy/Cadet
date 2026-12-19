package body Pipeline with SPARK_Mode is
   package C renames Credit;
   -- Slots 6..9 report the charge to each stage in pipeline order.
   Counter : constant array (Server) of Natural :=
     (Mux => 6, Compiler => 7, Optimizer => 8, Generator => 9);

   procedure Start (Now, Frequency : Word) is
   begin
      S := ((( (C.Root => Word'Min (Frequency / 4, C.Ticks'Last), others => 0),
               1, False, False), Client, Idle),
            Client, Frequency, Now, 0, 0, 0, 0, 0);
   end Start;

   procedure Dispatch (ESR, Now : Word; F : in out Bank) is
      D : Context renames S.Call;
      L : C.Book renames D.Funds;
      Who : constant Actor := S.Running;
      R : Frame renames F.Saved (Who);
      Data : constant Word := R (0);
      Key : constant Word := R (1);
      Id : constant Word := R (2);
      Op : constant Word := R (8);
      Elapsed : constant Word := Now - S.Previous;
      Before : constant Word := L.Left (C.Spent);
      Limit : constant Word := S.Hz / 500;
      OK : Boolean;
   begin
      F.Next := Halt;
      F.Timer := Word'Last;
      if not C.Valid (L) or (ESR /= SVC and (ESR /= IRQ or Who not in Server))
      then return; end if;
      S.Previous := Now;

      if D.State in Replied | Canceled then
         if Who = Client and Op = 8 then
            F.Stats (12 .. 13) := (Data, Now - S.Finished);
            if S.Mode = 2 and D.State = Canceled then
               -- Diagnostic only. Give the interrupted stub separate time
               -- to finish the loop and exercise its stale reply right.
               S.Running := Generator;
               F.Next := Offset (Generator);
               return;
            end if;
         elsif Who = Generator and S.Mode = 2 and ESR = SVC then
            S.Extra := S.Extra + Elapsed;
            Charge (D, Who, Key, Elapsed);
            if Op = 2 then
               Close (D, Who, Reply, Key, Id, OK);
               if OK then return; end if;
               R (0 .. 1) := (0, 0);
               F.Next := Offset (Who);
               return;
            elsif Op /= 8 then return; end if;
         else return;
         end if;
         if L.Open or C.Outstanding (L) /= 0 then return; end if;
         F.Stats (0 .. 4) := (S.Hz, S.Grant, L.Left (C.Root), L.Left (C.Spent), L.Epoch);
         F.Stats (14 .. 15) := (S.Control, S.Extra);
         F.Next := Passed;
         return;
      end if;

      case Who is
         when Client =>
            if D.State /= Idle or Op /= 1 or not Has (Who, Id, Call_Mux) then return; end if;
            S.Mode := R (3);
            S.Grant := (if S.Mode = 3 then Limit else L.Left (C.Root));
            C.Issue (L, S.Grant, OK);
            if not OK then return; end if;
            D.State := Active;
            D.Holder := Mux;
            F.Saved (Mux) (0 .. 1) := (Data, L.Epoch);
            S.Running := Mux;
            F.Stats (5) := 1;

         when Server =>
            if not Can_Run (D, Who, L.Epoch) then return; end if;
            -- Charge the current holder once, even on a timer interrupt.
            Charge (D, Who, L.Epoch, Elapsed);
            F.Stats (Counter (Who)) := L.Left (C.Spent) - Before;
            if ESR = IRQ then
               F.Stats (10 .. 11) := (R (32), R (19));
               F.Saved (Callback) (1) := L.Epoch;
               S.Running := Callback;
            elsif Op = 3 then
               Forward (D, Who, Key, Id, OK);
               if not OK then return; end if;
               F.Saved (D.Holder) (0 .. 1) := (Data, Key);
               S.Running := D.Holder;
               F.Stats (5) := F.Stats (5) + 1;
            elsif Op = 2 then
               Close (D, Who, Reply, Key, Id, OK);
               if not OK then return; end if;
               F.Saved (Client) (0 .. 1) := (Data, Key);
               S.Finished := Now;
               S.Running := Client;
            else return;
            end if;

         when Callback =>
            if Op /= 5 then return; end if;
            S.Control := S.Control + Elapsed;
            Close (D, Who, Cancel, Key, Id, OK);
            if OK then
               F.Saved (Client) (0 .. 1) := (1, 0);
               S.Finished := Now;
               S.Running := Client;
            else
               R (0 .. 1) := (0, 0);
            end if;
         when Unused => return;
      end case;

      if S.Running in Server then
         if not Can_Run (D, S.Running, L.Epoch) then return; end if;
         F.Timer := L.Left (C.Direct);
         -- The test callback is due after 2 ms of total donated service.
         -- A forward never restarts its countdown.
         if S.Mode in 1 | 2 then
            if L.Left (C.Spent) >= Limit then return; end if;
            F.Timer := Word'Min (F.Timer, Limit - L.Left (C.Spent));
         end if;
      end if;
      F.Next := Offset (S.Running);
   end Dispatch;
end Pipeline;
