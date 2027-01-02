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

   --  Link each scheduler to its neighbour. Port zero goes to the
   --  desktop for completion, port one wakes another potential thief.
   procedure Connect (CPUs : Word) is
      This, Peer : Word;
   begin
      if CPUs not in 2 .. 36 then Fail; end if;
      for CPU in Word range 1 .. CPUs - 1 loop
         This := Load (Box (CPU));
         Peer := Load (Box (CPU mod (CPUs - 1) + 1));
         if Peer /= This then Call (10, This, 1, Peer); end if;
      end loop;
   end Connect;

   procedure Admit (I : Channel; Id, CPUs : Word) is
      Runner : Word;
   begin
      for CPU in Word range 1 .. CPUs - 1 loop
         Runner := Load (Box (CPU));
         Call (19, Id, Runner);
      end loop;
      Store (Job (I), Id);
      Store (Home (I), 0);
   end Admit;

   --  Only admission and the final snapshot belong to the producer.
   --  Ring two doorbells so one throttled peer cannot strand the batch.
   procedure Publish (Jobs : Mask; CPUs : Word) is
      S, First, Target : Word;
   begin
      if CPUs not in 2 .. 36 then Fail; end if;
      S := Load (Gate);
      if not Quiet (S) then Fail; end if;
      if Jobs = 0 then return; end if;
      First := Hint (S);
      if First = 0 or First >= CPUs then First := 1; end if;
      Store (Gate, Open (S, Jobs));
      Target := Load (Box (First));
      Call (17, Target);
      if CPUs > 2 then
         Target := Load (Box (First mod (CPUs - 1) + 1));
         Call (17, Target);
      end if;
   end Publish;

   procedure Drain is
      S : Word;
   begin
      loop
         S := Load (Gate);
         exit when Quiet (S);
         Call (14, 0);
      end loop;
   end Drain;

   procedure Schedule (CPU, CPUs, Hz : Word; Observed : Word := 0) is
      Cursor, Turns, Stolen, Misses : Word := 0;
      Snapshot : Word := Observed;
      S, Desired, Id, Previous, Won, Next : Word;
      Which : Channel;
      Ran : Boolean;
      R : Report;
   begin
      Previous := Core;
      if CPU /= Previous or CPUs not in 2 .. 36 or CPU not in 1 .. CPUs - 1 then Fail; end if;
      Next := CPU mod (CPUs - 1) + 1;
      Store (Box (CPU) + 8, CPU);
      Notify_Owner;
      loop
         --  A read is only a hint. Commit the claim before reading the
         --  identity. Even a delayed contender must use the current job.
         loop
            if Snapshot = 0 then
               S := Load (Gate);
            else
               S := Snapshot;
               Snapshot := 0;
            end if;
            if Available (S) = 0 then
               if Platform.Apple then
                  Previous := Load (Shutdown);
                  if Previous = 1 then
                     Call (2, CPU);
                     Fail;
                  end if;
               end if;
               Call (14, 0);
            else
               for N in Word range 0 .. 15 loop
                  Which := Channel ((Cursor + N) mod 8);
                  if (Available (S) and Bit (Which)) /= 0 then
                     Previous := Load (Home (Which));
                     exit when Previous = CPU or N >= 8;
                  end if;
               end loop;
               if (Available (S) and Bit (Which)) = 0 then Fail; end if;
               Desired := Take (S, Which);
               Won := Swap (Gate, S, Desired);
               exit when Won /= 0;
               Misses := Misses + 1;
               Store (Box (CPU) + 48, Misses);
            end if;
         end loop;
         if Available (Desired) /= 0 then Notify_Peer (1); end if;
         Id := Load (Job (Which));
         Previous := Load (Home (Which));
         Control (4, Id, Hz / 500, 0, 0, R);
         --  A sleeping or finished actor returns Busy, a drained one
         --  returns No_Time. Neither is a turn or a change of placement.
         Ran := R.Status in 0 | 4 | 5 | Paused;
         Require (Ran or R.Status in No_Time | 7);
         Cursor := (Word (Which) + 1) mod 8;
         if Ran then
            if Previous /= 0 and Previous /= CPU then
               Stolen := Stolen + 1;
               Store (Steals (CPU), Stolen);
            end if;
            Turns := Turns + 1;
            Store (Box (CPU) + 16, Turns);
            Store (Home (Which), CPU);
         end if;
         loop
            S := Load (Gate);
            if (Held (S) and Bit (Which)) = 0 then Fail; end if;
            Desired := Finish (S, Which, Ran, Next);
            Won := Swap (Gate, S, Desired);
            exit when Won /= 0;
         end loop;
         if Quiet (Desired) then
            Notify_Owner;
         elsif Ran and Available (Desired) /= 0 then
            Notify_Peer (1);
         end if;
      end loop;
   end Schedule;

   --  One bounded exchange per yield. PL011 drains available input.
   --  VZ frames each exchange so the host can replay one lost answer.
   RX : constant Word := Serial_Page + 3840;
   Capacity : constant Word := (RX - TX) / 8;
   procedure Serial is
      --  The only data exchanged with the coordinator is a single page.
      function Read_Page (A : Word) return Word
        with Volatile_Function, Pre => A in Serial_Page .. Serial_Page + 4088 and A mod 8 = 0;
      function Read_Page (A : Word) return Word is (Load (A));
      procedure Write_Page (A, Data : Word)
        with Pre => A in Serial_Page .. Serial_Page + 4088 and A mod 8 = 0;
      procedure Write_Page (A, Data : Word) is
      begin
         Store (A, Data);
      end Write_Page;
      procedure Read_Word (Value : out Word) is
         Byte : Word;
      begin
         Value := 0;
         for I in 0 .. 7 loop
            Byte := Octet;
            if Byte > 255 then Fail; end if;
            Value := Value or Byte * 2 ** (8 * I);
         end loop;
      end Read_Word;

      --  VZ retains the last answer until the coordinator advances
      --  the sequence. A fresh driver can repeat an unfinished exchange.
      procedure Transfer (Count : Word) is
         Number : constant Word := Read_Page (Batch);
         Ack, Size, Byte, Interrupt : Word;
      begin
         if Count > Capacity then Fail; end if;
         Transmit (Number, 0);
         Transmit (Count, Boolean'Pos (Count = 0));
         for I in Word range 1 .. Count loop
            Byte := Read_Page (TX + (I - 1) * 8);
            Transmit (Byte, Boolean'Pos (I = Count));
         end loop;
         Read_Word (Ack);
         Read_Word (Size);
         if Ack /= Number or (if Count = 0 then Size not in 1 .. 32 else Size /= 0)
         then Fail; end if;
         for I in Word range 1 .. Size loop
            Byte := Octet;
            Write_Page (RX + (I - 1) * 8, Byte);
         end loop;
         Write_Page (Serial_Page + 8, Size);
         --  Owner's deliberate kill point. The peer has applied the
         --  batch, but the coordinator has not yet observed a yield.
         Interrupt := Read_Page (Interrupt_Batch);
         if Interrupt /= 0 then Fail; end if;
      end Transfer;
      Count, V : Word;
   begin
      if not Platform.Apple then Init; end if;
      loop
         Count := Read_Page (Serial_Page);
         if Platform.Apple then
            if Count = Word'Last then return; end if;
            Transfer (Count);
         elsif Count = 0 then
            V := Read_Page (Serial_Page + 16);
            if V /= 0 then V := Arm_Input; else V := 1; end if;
            if V /= 0 then
               loop
                  V := Octet;
                  pragma Loop_Invariant (Count < 32);
                  Write_Page (RX + Count * 8, V);
                  Count := Count + 1;
                  exit when Count = 32;
                  V := Readable;
                  exit when V = 0;
               end loop;
            end if;
            Write_Page (Serial_Page + 8, Count);
         else
            if Count > Capacity then Fail; end if;
            for I in Word range 1 .. Count loop
               V := Read_Page (TX + (I - 1) * 8);
               Transmit (V, Boolean'Pos (I = Count));
            end loop;
         end if;
         Pause_Turn;
      end loop;
   end Serial;

   --  Only the coordinator has reissue authority. Keep the pending
   --  operation, including the byte cursors, in its private address space.
   procedure Replace (Port : in out Link)
     with Pre => Port.Generation < 16_383,
       Post => Port.Generation = Port.Generation'Old + 1 and Port.Id /= Port.Id'Old
         and Port.Sequence = Port.Sequence'Old and Port.Unsent = Port.Unsent'Old
         and Port.Next = Port.Next'Old and Port.Available = Port.Available'Old
   is
      Old : constant Word := Port.Id;
      R : Report;
   begin
      Control (23, Old, 0, 0, 0, R);
      if R.Status /= 0 or R.Value <= Old then Fail; end if;
      Port.Id := R.Value;
      Port.Generation := Port.Generation + 1;
      Call (9, Port.Id, 16, Serial_Page, 1);
      Store (Queues, Port.Id);
   end Replace;

   procedure Exchange (Port : in out Link; Polling : Boolean := False) is
      R : Report;
      Throttled, Replaced : Boolean := False;
   begin
      Store (Serial_Page + 16, Boolean'Pos (Polling));
      Store (Serial_Page, Port.Unsent);
      if Platform.Apple then
         if Port.Sequence = Word'Last then Fail; end if;
         Port.Sequence := Port.Sequence + 1;
         Store (Batch, Port.Sequence);
         Store (Incarnation, Port.Generation);
         Store (Interrupt_Batch, Port.Interrupt_Next);
         Port.Interrupt_Next := 0;
      end if;
      loop
         Control (4, Port.Id, Max_Turn, 0, 0, R);
         Port.Turns := Port.Turns + 1;
         exit when R.Status = Paused;
         if Platform.Apple and R.Status = 5 then
            --  One recovery attempt per batch. A persistent fault or
            --  exhausted port space stops the link without recycling it.
            if Replaced or Port.Generation >= 16_383 then Fail; end if;
            Replace (Port);
            Replaced := True;
            Store (Incarnation, Port.Generation);
            Store (Interrupt_Batch, 0);
         else
            Require (R.Status = No_Time and R.Value /= 0);
            Port.Cutoffs := Port.Cutoffs + 1;
            Throttled := True;
            --  A cutoff preserves registers. Never resubmit the request.
            Call (14, R.Value);
         end if;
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

   procedure Poll (Port : in out Link; Ready : out Boolean) is
   begin
      Flush (Port);
      if Port.Available = 0 then
         Exchange (Port, True);
         Port.Available := Load (Serial_Page + 8);
         Require (Port.Available <= 32);
         Port.Next := 0;
      end if;
      Ready := Port.Available /= 0;
   end Poll;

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
