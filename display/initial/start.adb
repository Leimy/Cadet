with Pages; use Pages;
with Services; use Services;
with Desktop_Ports; use Desktop_Ports;
with Desktop;
--  One read-only program, independent address spaces. Only this EL0
--  bootstrap interprets entry arguments as desktop roles.
procedure Start (Role, Hz, CPUs, Grant, Period : Word) with SPARK_Mode is
   Coordinator : constant Word := 37;
   Driver : constant Word := 38;
   Scheduler_Time : constant Word := Hz / 250;
   Scheduler_Period : constant Word := Hz / 100;
   Owner, Child : Word;
   R : Report;

   procedure Create (Arg, Mask, Spare : Word; Id : out Word) is
      Result : Report;
   begin
      Control (1, Arg, Mask, Spare, 1, Result);
      Require (Result.Status = 0);
      Id := Result.Value;
   end Create;
begin
   Require (CPUs in 2 .. 36 and Hz >= 1000);
   case Role is
      when 0 =>
         for K in Word range 0 .. 1023 loop Store (Serial_Page + 8 * K, 0); end loop;
         Create (Coordinator, 1, 4, Owner);
         Call (18, Owner, Scheduler_Time, Scheduler_Period, 1);
         Create (Driver, 2, 0, Child);
         Call (9, Child, 14, Serial_Page, 1);
         Call (18, Child, Grant, Period, Owner);
         Store (Queues, Child);
         for CPU in Word range 1 .. CPUs - 1 loop
            Create (CPU, 0, 0, Child);
            Call (9, Child, 15, Queues, 1);
            Call (10, Child, 0, Owner);
            Call (18, Child, Scheduler_Time, Scheduler_Period, Owner);
            Store (Box (CPU), Child);
            Call (7, Child, CPU, Scheduler_Time);
         end loop;
         --  Wait in the synchronous call. There is no init event loop.
         loop
            Control (4, Owner, Max_Turn, 0, 0, R);
            exit when R.Status = 0;
            if R.Status = No_Time then
               Require (R.Value /= 0);
               Call (14, R.Value);
            else
               Require (R.Status = Paused);
            end if;
         end loop;
      when Coordinator => Desktop (Hz, CPUs);
      when Driver => Serial;
      when others => Schedule (Role, Hz);
   end case;
end Start;
