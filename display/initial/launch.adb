with Pages; use Pages;
with Services; use Services;
with Desktop_Ports; use Desktop_Ports;
procedure Launch (Hz, CPUs, Grant, Period, Limit, Window : Word;
                  Reservations : Word := 10; Ticket : Word := 0) with SPARK_Mode is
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
   if CPUs not in 2 .. 36 then Fail; end if;
   declare
      Last, Generation : Word := 0;
   begin
      if Ticket >= 65536 then
         Last := Load (Batch);
         Generation := Load (Incarnation);
         Require (Generation < 16_383);
         Generation := Generation + 1;
      end if;
      for K in Word range 0 .. 1023 loop Store (Serial_Page + 8 * K, 0); end loop;
      Store (Warm_Ticket, Ticket);
      Store (Batch, Last);
      Store (Incarnation, Generation);
   end;
   Create (Coordinator, 1, Reservations, Owner);
   Call (18, Owner, Limit, Window, 1);
   Create (Driver, 2, 0, Child);
   Call (9, Child, 16, Serial_Page, 1);
   Call (18, Child, Grant, Period, Owner);
   Store (Queues, Child);
   for CPU in Word range 1 .. CPUs - 1 loop
      Create (CPU, 0, 0, Child);
      Call (9, Child, 17, Queues, 1);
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
         --  Publish the observed cutoff and deadline for the services.
         Child := Stamp;
         Store (Cutoff, Child);
         Store (Renewal, R.Value);
         Call (14, R.Value);
      else
         Require (R.Status = Paused);
      end if;
   end loop;
end Launch;
