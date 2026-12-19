package body Delivery with SPARK_Mode is
   package R renames Relay;
   package C renames Credit;

   procedure Close (IPC : in out Chain.Context; Who : R.Role;
                    Op, Arg, Key : Word; OK : out Boolean) is
   begin
      OK := Can_Close (IPC, Who, Op, Arg, Key);
      if OK then IPC.At_Phase := Chain.Idle; end if;
   end Close;

   procedure Start (Now, Frequency : Word) is
      Pool : constant Word := Word'Min (Frequency, C.Ticks'Last);
   begin
      R.Start (Now, Frequency);
      D.Mode := Nested_Call;
      D.Budget := ((C.Root => Pool, others => 0), 1, False, False);
      D.Result := 0;
      D.Control_Ticks := 0;
      D.Parked_At := 0;
      D.Waited := 0;
      D.Stops := 0;
      D.Resumes := 0;
      D.Last_PC := 0;
      D.Resume_PC := 0;
      D.Compiles := 0;
      D.Delivered := 0;
   end Start;

   procedure Step (ESR, Now : Word; F : in out R.Bank) is
      Who : constant R.Role := R.S.Who;
      M : R.Frame renames F.Saved (R.Mux);
      A : R.Frame renames F.Saved (R.Agent);
      IPC : Chain.Context renames R.S.IPC;
      Elapsed : constant Word := Now - R.S.Previous;
      OK : Boolean;
      Accepted : Boolean := False;
   begin
      if D.Mode = Nested_Call then
         -- Reuse the entire A -> mux -> compiler handoff, including B's
         -- mid-compile sponsorship. Take over only on the actual reply.
         R.Step (ESR, Now, F);
         if Who = R.Compiler and F.Next = Mux_Frame and IPC.At_Phase = Chain.Returning then
            D.Result := M (0);
            D.Compiles := D.Compiles + 1;
            D.Mode := Original;
            F.Timer := IPC.Remaining;
         end if;
         return;
      end if;

      F.Next := R.Halt;
      F.Timer := Word'Last;
      if not C.Valid (D.Budget) or (ESR /= R.SVC and ESR /= R.IRQ)
        or (ESR = R.IRQ and Who /= R.Mux)
      then return; end if;
      R.S.Previous := Now;
      if D.Mode = Answered then
         if Who = R.Client and F.Saved (R.Client) (8) = 8
           and F.Saved (R.Client) (0) = D.Delivered and not D.Budget.Open
           and IPC.At_Phase = Chain.Idle and D.Compiles = 1
         then
            F.Stats := (R.S.Hz, D.Compiles, D.Result, D.Delivered,
                        F.Stats (7), IPC.Remaining, D.Budget.Left (C.Spent),
                        D.Budget.Left (C.Root), D.Control_Ticks, D.Waited,
                        D.Stops, D.Resumes, D.Last_PC, D.Resume_PC,
                        F.Stats (14), R.S.Link.Funds (Backing.Patron).Left (C.Spent));
            F.Next := R.Passed;
         end if;
         return;
      end if;

      if IPC.At_Phase /= Chain.Returning then return; end if;
      case D.Mode is
         when Original | Sponsored =>
            if Who /= R.Mux then return; end if;
            if D.Mode = Original then
               -- The test's long return computation must hit a real IRQ.
               if ESR /= R.IRQ or D.Budget.Open then return; end if;
               Chain.Step (IPC, Chain.Invalid, 0, Elapsed, OK);
               if OK or IPC.Remaining /= 0 then return; end if;
            else
               if not D.Budget.Open then return; end if;
               C.Charge (D.Budget, C.Direct, Elapsed);
               if ESR = R.SVC then
                  Close (IPC, Who, M (8), M (1), M (2), Accepted);
                  if not Accepted then
                     M (0 .. 1) := (0, 0);
                     if D.Budget.Left (C.Direct) > 0 then
                        F.Timer := D.Budget.Left (C.Direct);
                        F.Next := Mux_Frame;
                        return;
                     end if;
                  end if;
               end if;
               C.Revoke (D.Budget, D.Budget.Epoch, OK);
               if not OK then return; end if;
            end if;

            if Accepted then
               D.Delivered := M (0);
               F.Saved (R.Client) (0 .. 1) := (D.Delivered, IPC.Root);
            else
               -- The result and ticket live with the mux. The snapshot
               -- is a test oracle and is never used to reconstruct a reply.
               if M (20) /= D.Result or M (19) /= IPC.Root then return; end if;
               for I in R.Frame'Range loop
                  Saved (I) := M (I);
               end loop;
               D.Stops := D.Stops + 1;
               D.Parked_At := Now;
               D.Last_PC := M (32);
               D.Mode := Waiting;
               A (0 .. 1) := (D.Budget.Epoch, IPC.Root);
               R.S.Who := R.Agent;
               F.Next := Agent_Frame;
               return;
            end if;

         when Waiting =>
            if Who /= R.Agent or D.Budget.Open or IPC.Remaining /= 0 then return; end if;
            -- The controller runs on separate time. No parked caller pays.
            D.Control_Ticks := D.Control_Ticks + Elapsed;
            if A (8) = 9 and A (1) = Fund_Slot and A (2) = D.Budget.Epoch
              and D.Budget.Epoch /= 0
            then
               C.Issue (D.Budget, A (0), OK);
               if OK then
                  for I in R.Frame'Range loop
                     if M (I) /= Saved (I) then return; end if;
                  end loop;
                  D.Waited := D.Waited + (Now - D.Parked_At);
                  D.Resumes := D.Resumes + 1;
                  D.Resume_PC := M (32);
                  D.Mode := Sponsored;
                  F.Timer := D.Budget.Left (C.Direct);
                  R.S.Who := R.Mux;
                  F.Next := Mux_Frame;
                  return;
               end if;
            end if;
            Close (IPC, Who, A (8), A (1), A (2), Accepted);
            if not Accepted then
               A (0 .. 1) := (0, 0);
               F.Next := Agent_Frame;
               return;
            end if;
            D.Waited := D.Waited + (Now - D.Parked_At);
            D.Delivered := 1;
            F.Saved (R.Client) (0 .. 1) := (1, 0);

         when Nested_Call | Answered => return;
      end case;

      F.Stats (14) := Now - R.S.Called;
      D.Mode := Answered;
      R.S.Who := R.Client;
      F.Next := 0;
   end Step;
end Delivery;
