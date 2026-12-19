package body Tail with SPARK_Mode is
   procedure Start (Now, Frequency : Word) is
   begin
      S.P := Start_A;
      S.Calls := Initial;
      S.Money := (Initial_Time, Initial_Time, 0, 0);
      S.Hz := Frequency;
      S.Previous := Now;
      S.Scenario := 0;
      S.Stopped := 0;
      S.Frozen_B := 0;
      S.Other_Time := 0;
      for I in Frame'Range loop S.Snapshot (I) := 0; end loop;
   end Start;

   procedure Dispatch (ESR, Now : Word; F : in out Bank) is
      Who : constant Actor := Running (S.P);
      R : Frame renames F.Saved (Who);
      M : Frame renames F.Saved (Mux);
      Op : constant Word := R (8);
      Key : constant Word := R (1);
      Id : constant Word := R (2);
      Data : constant Word := R (0);
      T : Table renames S.Calls;
      Elapsed : constant Word := Now - S.Previous;
      OK : Boolean;
   begin
      F.Next := Halt;
      F.Timer := Word'Last;
      if ESR /= SVC and (ESR /= IRQ or S.P /= Serve_B) then return; end if;
      S.Previous := Now;
      case S.P is
         when Forward | Compute | Try_Reply =>
            Accounts.Charge (S.Money, True, Elapsed);
         when Serve_B | Finish_B =>
            Accounts.Charge (S.Money, False, Elapsed);
         when Try_Cancel | Late_Cancel | Late_Reply =>
            -- Control and adversarial test work have their own time.
            S.Other_Time := S.Other_Time + Elapsed;
         when others => null;
      end case;

      case S.P is
         when Start_A | Start_B =>
            if Op /= 1 then return; end if;
            declare
               C : constant Caller := (if Who = Client_A then A else B);
            begin
               Open (T, C, Id, OK);
               if not OK then return; end if;
               M (0 .. 1) := (Data, T (C).Ticket);
               if C = A then
                  S.Scenario := R (3);
                  S.P := Forward;
               else
                  S.P := Serve_B;
               end if;
            end;

         when Forward =>
            -- Tail-call-and-receive. The compiler is waiting in this fixture.
            -- The first successful move consumes the mux's reply authority.
            if Op /= 3 or Index (Key) /= A then return; end if;
            Apply (T, Who, Tail_Call, Key, Id, OK);
            if OK then
               F.Saved (Compiler) (0 .. 1) := (Data, Key);
               S.P := Compute;
            else
               R (0 .. 1) := (0, 0);
            end if;

         when Compute =>
            -- The compiler yields before committing its reply. Run B.
            if Op /= 4 or T (A).State /= At_Compiler then return; end if;
            S.P := Start_B;

         when Serve_B =>
            if ESR = SVC then
               -- Mux has retained the old number. It cannot still reply to A.
               if Op /= 2 or Index (Key) /= A then return; end if;
               Apply (T, Who, Reply, Key, Id, OK);
               if OK then return; end if;
               M (0 .. 1) := (0, 0);
               F.Timer := S.Hz / 500;
            else
               if T (B).State /= At_Mux or M (19) /= T (B).Ticket then return; end if;
               S.Stopped := Now;
               S.Frozen_B := S.Money.B;
               for I in Frame'Range loop S.Snapshot (I) := M (I); end loop;
               S.P := (if S.Scenario = 0 then Try_Reply else Try_Cancel);
            end if;

         when Try_Reply | Try_Cancel | Late_Reply | Late_Cancel =>
            if T (B).State /= At_Mux
              or (S.P in Late_Reply | Late_Cancel and T (A).State not in Replied | Canceled)
            then return; end if;
            if Who = Compiler and Op = 2 then
               Apply (T, Who, Reply, Key, Id, OK);
            elsif Who = Callback_A and Op = 5 then
               Apply (T, Who, Cancel, Key, Id, OK);
            elsif S.P in Late_Reply | Late_Cancel and Op = 6 then
               -- The losing actor acknowledged rejection.
               S.P := Finish_B;
               OK := False;
            else
               return;
            end if;
            if OK then
               F.Saved (Client_A) (0 .. 1) :=
                 (if Who = Compiler then (Data, Key) else (1, 0));
               F.Stats (0) := Now - S.Stopped;
               S.P := Wake_A;
            else
               R (0 .. 1) := (0, 0);
            end if;

         when Wake_A =>
            if Op /= 8 then return; end if;
            F.Stats (1) := Data;
            F.Stats (2) := Key;
            S.P := (case S.Scenario is
                       when 0 => Late_Cancel,
                       when 1 => Finish_B,
                       when others => Late_Reply);

         when Finish_B =>
            if Op /= 2 or Index (Key) /= B then return; end if;
            Apply (T, Who, Reply, Key, Id, OK);
            if not OK then return; end if;
            F.Saved (Client_B) (0 .. 1) := (Data, Key);
            S.P := Wake_B;

         when Wake_B =>
            if Op /= 8 or T (B).State /= Replied or T (A).State not in Replied | Canceled
            then return; end if;
            F.Stats (7 .. 15) := (Data, Key, S.Hz, S.Scenario,
                                 Initial_Time - S.Money.A, Initial_Time - S.Money.B,
                                 S.Other_Time, S.Snapshot (24), S.Snapshot (0));
            F.Next := Passed;
            return;
      end case;
      if S.P = Finish_B then
         for I in Frame'Range loop
            if M (I) /= S.Snapshot (I) then return; end if;
         end loop;
         F.Stats (3 .. 6) := (Now - S.Stopped, S.Frozen_B - S.Money.B,
                              S.Snapshot (32), M (32));
      end if;
      F.Next := Offset (S.P);
   end Dispatch;
end Tail;
