with Desktop_Ports; use Desktop_Ports;
package body Services with SPARK_Mode is
   procedure Require (OK : Boolean) is
   begin
      if not OK then Fail; end if;
   end Require;

   procedure Call (Op, Id : Word; A, B, D : Word := 0) is
      R : Report;
   begin
      Control (Op, Id, A, B, D, R);
      Require (R.Status = 0);
   end Call;

   --  Four independent ready entries per CPU. Rotate after each selection.
   --  Only the local scheduler chooses a turn and actually runs the child.
   procedure Schedule (CPU, Hz : Word) is
      Cursor, Turns : Word := 0;
      Id, Which : Word;
      R : Report;
   begin
      Which := Core;
      Require (Which = CPU);
      Store (Box (CPU) + 8, CPU);
      Notify_Owner;
      loop
         for N in Word range 0 .. 3 loop
            Which := (Cursor + N) mod 4;
            Id := Load (Entry_At (CPU, Which));
            exit when Id /= 0;
         end loop;
         if Id = 0 then
            Call (14, 0);
         else
            Control (4, Id, Hz / 500, 0, 0, R);
            Require (R.Status in 0 | Paused | 5);
            Cursor := (Which + 1) mod 4;
            Turns := Turns + 1;
            Store (Box (CPU) + 16, Turns);
            Store (Entry_At (CPU, Which), 0);
            Notify_Owner;
         end if;
      end loop;
   end Schedule;

   --  The serial actor alone touches the UART. One bounded exchange per
   --  yield. RX waits for the first byte only, then drains available input.
   RX : constant Word := Serial_Page + 3840;
   Capacity : constant Word := (RX - TX) / 8;
   procedure Serial is
      Count, V : Word;
   begin
      Init;
      loop
         Count := Load (Serial_Page);
         if Count = 0 then
            loop
               V := Octet;
               Store (RX + Count * 8, V);
               Count := Count + 1;
               exit when Count = 32;
               V := Readable;
               exit when V = 0;
            end loop;
            Store (Serial_Page + 8, Count);
         else
            Require (Count <= Capacity);
            for I in Word range 1 .. Count loop
               V := Load (TX + (I - 1) * 8);
               Transmit (V);
            end loop;
         end if;
         Pause_Turn;
      end loop;
   end Serial;

   procedure Exchange (Port : in out Link) is
      R : Report;
      Throttled : Boolean := False;
   begin
      Store (Serial_Page, Port.Unsent);
      loop
         Control (4, Port.Id, Max_Turn, 0, 0, R);
         Port.Turns := Port.Turns + 1;
         exit when R.Status = Paused;
         Require (R.Status = No_Time and R.Value /= 0);
         Port.Cutoffs := Port.Cutoffs + 1;
         Throttled := True;
         --  The operation is still in the child's saved registers. No
         --  resubmission, extra grant, or polling while waiting for credit.
         Call (14, R.Value);
      end loop;
      if Throttled then Port.Renewals := Port.Renewals + 1; end if;
   end Exchange;

   procedure Flush (Port : in out Link) is
   begin
      if Port.Unsent /= 0 then
         Exchange (Port);
         Port.Unsent := 0;
      end if;
   end Flush;

   procedure Send (Port : in out Link; Value : Word) is
   begin
      if Port.Unsent = Capacity then Flush (Port); end if;
      Store (TX + Port.Unsent * 8, Value);
      Port.Unsent := Port.Unsent + 1;
   end Send;

   procedure Receive (Port : in out Link; Value : out Word) is
   begin
      Flush (Port);
      if Port.Available = 0 then
         Exchange (Port);
         Port.Available := Load (Serial_Page + 8);
         Require (Port.Available in 1 .. 32);
         Port.Next := 0;
      end if;
      Value := Load (RX + Port.Next * 8);
      Port.Next := Port.Next + 1;
      Port.Available := Port.Available - 1;
   end Receive;
end Services;
