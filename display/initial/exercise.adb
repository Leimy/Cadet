with Pages; use Pages;
with Services; use Services;
with Desktop_Ports; use Desktop_Ports;

--  Test coordinator linked in place of Desktop. The initialization,
--  serial driver, run queues and kernel are the production objects.
procedure Exercise (Hz, CPUs : Word) with SPARK_Mode is
   Driver, Runner, Child, Limit, Boundary, First, Done, CPU, Pending : Word;
   R : Report;
begin
   CPU := Core;
   if CPU /= 0 then
      --  A private child on the last CPU. Its only output is a receipt.
      Call (2, CPU);
      Fail;
   end if;
   if CPUs not in 2 .. 36 then Fail; end if;
   CPU := CPUs - 1;
   Driver := Load (Queues);
   Runner := Load (Box (CPU));
   Control (1, 37, 0, 0, Hz / 1000, R);
   Require (R.Status = 0);
   Child := R.Value;
   Call (3, Child, Runner);

   --  Deliberately cross a timer boundary in the middle of a write.
   for K in Word range 0 .. 447 loop Store (TX + 8 * K, K); end loop;
   Store (Serial_Page, 448);
   loop
      Control (4, Driver, Max_Turn, 0, 0, R);
      exit when R.Status = No_Time;
      Require (R.Status = Paused);
   end loop;
   First := Stamp;
   Limit := R.Value;
   Boundary := Limit;
   Control (4, Driver, Max_Turn, 0, 0, R);
   Require (R.Status = No_Time and R.Value = Limit);
   Store (Entry_At (CPU, 0), Child);
   Call (17, Runner);
   loop
      Pending := Load (Entry_At (CPU, 0));
      exit when Pending = 0;
      Call (14, 0);
   end loop;
   Control (5, Child, 0, 0, 0, R);
   Done := Stamp;
   Require (R.Status = 0 and R.Value = CPU and First < Done and Done < Limit);
   loop
      Call (14, Limit);
      Control (4, Driver, Max_Turn, 0, 0, R);
      exit when R.Status = Paused;
      Require (R.Status = No_Time and R.Value > Limit);
      Limit := R.Value;
   end loop;
   Store (TX, First);
   Store (TX + 8, Done);
   Store (TX + 16, Boundary);
   Store (TX + 24, CPU);
   Store (Serial_Page, 4);
   loop
      Control (4, Driver, Max_Turn, 0, 0, R);
      exit when R.Status = Paused;
      Require (R.Status = No_Time);
      Call (14, R.Value);
   end loop;
end Exercise;
