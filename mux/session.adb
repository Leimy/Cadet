package body Session with SPARK_Mode is
   procedure Start (Now, Frequency : Word) is
   begin
      S := (Start_A, (Initial, Initial, 0, 0), Pending, None, False,
            0, 0, 0, Frequency, Now, 0, 0, 0, 0);
   end Start;

   procedure Dispatch (ESR, Now : Word; F : in out Bank) is
      P : constant Phase := S.At_Phase;
      Who : constant Actor := Running (P);
      Op : constant Word := F.Saved (Who) (8);
      Arg : constant Word := F.Saved (Who) (1);
      Data : constant Word := F.Saved (Who) (0);
      Elapsed : constant Word := Now - S.Previous;
      Amount : constant Word := S.Frequency / 200;
      OK : Boolean;
      Done : Boolean := False;
   begin
      F.Next := Halt;
      F.Timer := 0;
      S.Previous := Now;
      if P /= Cleanup_A then
         Charge (S.Money, Bills_A (P), Elapsed);
         if (if Bills_A (P) then S.Money.A else S.Money.B) = 0 then
            return;
         end if;
      end if;
      if (ESR /= SVC and ESR /= IRQ)
        or (ESR = IRQ and P not in Compile_A | Cleanup_A)
        or S.Money.A > Word'Last - S.Money.Held
        or S.Money.Paid > Word'Last - S.Money.Held
      then
         return;
      end if;

      case P is
         when Start_A =>
            if Op /= 1 or not Has (Who, Arg, Call_Mux)
              or F.Saved (Who) (2) not in 1 .. 2
            then return; end if;
            S.Deferred := F.Saved (Who) (2) = 2;
            Reserve (S.Money, Amount, OK);
            if not OK then return; end if;
            F.Saved (Mux) (0 .. 1) := (Data, 2);
            S.At_Phase := Park_A;
         when Park_A =>
            if Op /= 3 or Arg /= 2 then return; end if;
            S.At_Phase := Start_B;
         when Start_B =>
            if Op /= 1 or not Has (Who, Arg, Call_Mux) then return; end if;
            F.Saved (Mux) (0 .. 1) := (Data, 4);
            S.At_Phase := Select_A;
         when Select_A =>
            if Op /= 1 or Arg /= 2
              or not Has (Mux, F.Saved (Mux) (3), Call_Compiler)
            then return; end if;
            S.B_Parked := S.Money.B;
            F.Saved (Worker_A) (0 .. 1) := (Data, 3);
            S.At_Phase := Compile_A;
            F.Timer := S.Frequency / 50;
         when Compile_A =>
            if ESR = IRQ then
               -- IRQ wakes the client callback. It has no authority over B.
               F.Saved (Callback) (0 .. 1) := (0, 2);
               S.At_Phase := Cancel_A;
            elsif Op = 2 and Arg = 3 then
               F.Saved (Mux) (0 .. 1) := (Data, 3);
               F.Timer := Word'Last;
               S.At_Phase := Return_A;
            else
               return;
            end if;
         when Cancel_A =>
            if Op = 6 and Arg = 2 and Has (Client_A, Data, Cancel_Own) then
               S.Closed := Now;
               S.A_Result := Canceled;
               F.Saved (Client_A) (0 .. 1) := (1, 0);
               S.At_Phase := Notify_A;
            else
               F.Saved (Callback) (0 .. 1) := (0, 0);
            end if;
         when Return_A =>
            if Op /= 2 or Arg /= 2 then return; end if;
            S.Closed := Now;
            S.A_Result := Completed;
            F.Saved (Client_A) (0 .. 1) := (Data, 2);
            S.At_Phase := Notify_A;
         when Notify_A =>
            if Op /= 4 or S.Money.B /= S.B_Parked then return; end if;
            S.A_Before := S.Money.A;
            if S.A_Result = Completed then
               Settle (S.Money, 0);
               F.Saved (Mux) (0 .. 1) := (0, 4);
               S.At_Phase := Select_B;
            elsif S.A_Result = Canceled and S.Money.Held > 0 then
               F.Saved (Mux) (0 .. 1) := (1, 0);
               S.At_Phase := (if S.Deferred then Select_B else Cleanup_A);
            else
               return;
            end if;
         when Cleanup_A =>
            if S.A_Result /= Canceled or S.Money.B /= S.B_Cleanup then return; end if;
            S.Raw := Elapsed;
            if ESR = IRQ or Elapsed >= S.Money.Held then
               S.Cleanup := Quarantined;
               Settle (S.Money, S.Money.Held);
            elsif Op = 5 and Arg = 2 then
               S.Cleanup := Released;
               Settle (S.Money, Elapsed);
            else
               return;
            end if;
            F.Timer := Word'Last;
            if S.Deferred then
               Done := True;
            else
               S.At_Phase := Select_B;
            end if;
         when Select_B =>
            if Op = 1 and Arg = 4
              and Has (Mux, F.Saved (Mux) (3), Call_Compiler)
            then
               F.Saved (Worker_B) (0 .. 1) := (Data, 5);
               S.At_Phase := Compile_B;
            else
               return;
            end if;
         when Compile_B =>
            if Op /= 2 then return; end if;
            if Arg = 3 then
               F.Saved (Worker_B) (0 .. 1) := (0, 0);
            elsif Arg = 5 then
               F.Saved (Mux) (0 .. 1) := (Data, 5);
               S.At_Phase := Return_B;
            else
               return;
            end if;
         when Return_B =>
            if Op /= 2 then return; end if;
            if Arg = 2 then
               F.Saved (Mux) (0 .. 1) := (0, 0);
            elsif Arg = 4 then
               F.Saved (Client_B) (0 .. 1) := (Data, 4);
               S.At_Phase := Notify_B;
            else
               return;
            end if;
         when Notify_B =>
            if Op /= 4 then return; end if;
            S.B_Latency := Now - S.Closed;
            if S.Deferred and S.A_Result = Canceled then
               S.At_Phase := Cleanup_A;
            else
               Done := True;
            end if;
      end case;

      if Done then
         if S.B_Parked = S.B_After and S.Money.Held = 0 and S.Money.Paid <= Amount
           and S.Money.A = S.A_Before + (Amount - S.Money.Paid)
         then
            F.Stats := (S.Frequency, Amount, S.Raw, S.Money.Paid,
                        Amount - S.Money.Paid, S.A_Before, S.Money.A,
                        S.B_Parked, S.Money.B, Word (Result'Pos (S.A_Result)),
                        Word (Cleanup_State'Pos (S.Cleanup)), S.Money.Held,
                        S.B_After, S.B_Latency, S.B_Cleanup, Boolean'Pos (S.Deferred));
            F.Next := Passed;
         end if;
         return;
      elsif S.At_Phase = Cleanup_A then
         S.B_Cleanup := S.Money.B;
         F.Timer := S.Money.Held;
         F.Saved (Cleaner) (0 .. 1) := (S.Money.Held, 2);
      elsif S.At_Phase = Select_B then
         S.B_After := S.Money.B;
      end if;
      F.Next := Offset (S.At_Phase);
   end Dispatch;
end Session;
