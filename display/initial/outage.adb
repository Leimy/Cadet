with Pages; use Pages;
with Desktop_Ports; use Desktop_Ports;
with Services; use Services;
with Launch;

--  A controlled EL0 boot. CPU 1 saves a child and sits out the race.
--  Two or more peers enter the production loop after CPU 0 has gone
--  over budget. The timer gates below belong only to this test image.
procedure Outage (Role, Hz, CPUs, Grant, Period : Word) with SPARK_Mode is
   Worker : constant Word := 39;
   Test_Page : constant Word := Shared + 13 * 4096;
   Stage : constant Word := Queues + 48;
   Release_At : constant Word := Queues + 56;
   Budget : constant Word := Hz / 250;
   Id, CPU, T, V, Limit, Result, Refund, Count, Seen, Rival, Misses, Turns : Word;
   Port : Link := (others => 0);
   R : Report;

   procedure Wait_For (Address : Word; Data : out Word) is
   begin
      loop
         Data := Load (Address);
         exit when Data /= 0;
         Call (14, 0);
      end loop;
   end Wait_For;

   procedure Ring (Index : Word) is
      Target : Word;
   begin
      Target := Load (Box (Index));
      Call (17, Target);
   end Ring;
begin
   if CPUs not in 4 .. 36 then Fail; end if;
   case Role is
      when 0 =>
         Launch (Hz, CPUs, Grant, Period, Hz / 50, Hz / 4);
      when Driver => Serial;
      when Coordinator =>
         Connect (CPUs);
         Port.Id := Load (Queues);
         Control (1, Worker, 0, 0, Budget, R);
         Require (R.Status = 0);
         Id := R.Value;
         Call (9, Id, 13, Test_Page, 1);
         CPU := Load (Box (1));
         Call (3, Id, CPU);
         Store (Job (0), Id);
         Ring (1);
         Wait_For (Home (0), V);
         Require (V = 1);
         Call (3, Id, 0);
         Store (Stage, 1);
         Ring (1);
         Wait_For (Box (1) + 32, V);
         Require (V = 1);
         Admit (0, Id, CPUs);
         Store (Home (0), 1);
         T := Stamp;
         Store (Release_At, T + Hz / 16);
         Publish (1, CPUs);
         Ring (CPUs - 1);

         --  Deliberately spend the rest of the coordinator's grant.
         --  Only init can observe the No_Time return and record its time.
         loop
            Limit := Load (Renewal);
            exit when Limit /= 0;
         end loop;
         T := Stamp;
         Require (T >= Limit);
         Drain;
         Control (5, Id, 0, 0, 0, R);
         Result := R.Value;
         Refund := R.Tag;
         Require (R.Status = 0 and Result = 42 and Refund in 1 .. Budget - 1);
         Control (5, Id, 0, 0, 0, R);
         Require (R.Status = 1);
         Count := 0;
         Misses := 0;
         Turns := 0;
         for K in Word range 1 .. CPUs - 1 loop
            V := Load (Steals (K));
            Count := Count + V;
            V := Load (Box (K) + 48);
            Misses := Misses + V;
            V := Load (Box (K) + 16);
            Turns := Turns + V;
         end loop;
         V := Load (Cutoff);
         Send (Port, V);
         for K in Word range 0 .. 3 loop
            V := Load (Test_Page + K * 8);
            Send (Port, V);
         end loop;
         Send (Port, Limit);
         Send (Port, T);
         Send (Port, Count);
         Send (Port, Result);
         Send (Port, Budget);
         Send (Port, Refund);
         Send (Port, Misses);
         Send (Port, Turns);
         Flush (Port);
         Require (Port.Unsent = 0);
      when Worker =>
         CPU := Core;
         Require (CPU = 1);
         Result := 6;
         Pause_Turn;
         T := Stamp;
         Store (Test_Page, T);
         CPU := Core;
         Store (Test_Page + 8, CPU);
         for I in 1 .. 6 loop
            Result := Result + 6;
            Pause_Turn;
         end loop;
         T := Stamp;
         Store (Test_Page + 16, T);
         Store (Test_Page + 24, Result);
         Call (2, Result);
      when 1 =>
         Wait_For (Job (0), Id);
         Control (4, Id, Hz / 500, 0, 0, R);
         Require (R.Status = Paused);
         Store (Home (0), 1);
         Notify_Owner;
         Wait_For (Stage, V);
         Control (4, Id, Hz / 500, 0, 0, R);
         Require (V = 1 and R.Status = 1);
         Store (Box (1) + 32, 1);
         Notify_Owner;
         loop Call (14, 0); end loop;
      when others =>
         if Role /= 2 and Role /= CPUs - 1 then
            loop Call (14, 0); end loop;
         end if;
         Wait_For (Release_At, T);
         Call (14, T);
         V := Load (Renewal);
         Require (V /= 0);
         --  Both contenders have observed the very same queue before
         --  either tries to claim it. A delay cannot make both winners.
         Seen := Load (Gate);
         Require (Seen /= 0);
         Store (Box (Role) + 40, Seen);
         Rival := (if Role = 2 then CPUs - 1 else 2);
         loop
            V := Load (Box (Rival) + 40);
            exit when V /= 0;
         end loop;
         Require (Seen = V);
         Schedule (Role, CPUs, Hz, Seen);
   end case;
end Outage;
