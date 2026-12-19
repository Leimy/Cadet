package body Relay with SPARK_Mode is
   package B renames Backing;
   package C renames Credit;
   use type B.Actor;

   procedure Start (Now, Frequency : Word) is
      Unit : constant Word := Word'Min (Frequency / 200, C.Ticks'Last / 200);
   begin
      -- A partitions 60 ms into a 10 ms mux reserve and a 50 ms pool
      -- for the compiler. The second sponsor has an independent 1 s pool.
      S.IPC := (Chain.Idle, 0, 2 * Unit);
      for I in B.Sponsor loop
         S.Link.Funds (I) :=
           ((C.Root => (case I is
                          when B.Parent => 10 * Unit,
                          when B.Patron => 200 * Unit, when others => 0),
             C.Sibling => (if I = B.Outsider then 100 * Unit else 0),
             others => 0), 1, False, False);
      end loop;
      S.Link.Mode := B.Parked;
      S.Link.Owner := B.Parent;
      S.Link.Generation := 0;
      S.Link.Ticket := 1;
      S.Who := Client;
      S.Hz := Frequency;
      S.Previous := Now;
      S.Called := 0;
      S.Parked := 0;
      S.Frozen := 0;
      S.Grant := 0;
   end Start;

   procedure Step (ESR, Now : Word; F : in out Bank) is
      Who : constant Role := S.Who;
      R : Frame renames F.Saved (Who);
      Data : constant Word := R (0);
      Arg : constant Word := R (1);
      Op : constant Word := R (8);
      Elapsed : constant Word := Now - S.Previous;
      Unit : constant Word := S.Hz / 200;
      L : B.State renames S.Link;
      IPC : Chain.Context renames S.IPC;
      OK : Boolean;
      Next : Role := Who;
   begin
      F.Next := Halt;
      F.Timer := Word'Last;
      if not B.Valid (L) or Unit not in 1 .. C.Ticks'Last / 200
        or (ESR /= SVC and (ESR /= IRQ or Who /= Compiler))
      then return; end if;
      S.Previous := Now;
      case Who is
         when Client =>
            if IPC.At_Phase /= Chain.Idle then return; end if;
            if Op = 8 and IPC.Root = 2 and L.Mode in B.Parked | B.Retired then
               F.Stats (0) := S.Hz;
               F.Stats (1) := S.Grant;
               F.Stats (2) := L.Funds (B.Parent).Left (C.Spent);
               F.Stats (3) := L.Funds (B.Parent).Left (C.Root);
               F.Stats (4) := L.Funds (B.Patron).Left (C.Spent);
               F.Stats (5) := L.Funds (B.Patron).Left (C.Root);
               F.Stats (8) := IPC.Remaining;
               F.Stats (11) := L.Funds (B.Outsider).Left (C.Spent);
               F.Stats (15) := Data;
               F.Next := Passed;
               return;
            end if;
            if Op /= 1 or IPC.Root /= 0 or R (2) not in 1 | 8
              or not Chain.Has (Chain.Client, Arg, Chain.Call_Mux)
            then return; end if;
            S.Called := Now;
            S.Grant := Unit * R (2);
            B.Control (L, B.Parent, 1, L.Ticket, S.Grant, OK);
            if not OK then return; end if;
            Chain.Step (IPC, Chain.Call, Arg, 0, OK);
            if not OK then return; end if;
            F.Saved (Mux) (0 .. 1) := (Data, IPC.Root);
            Next := Mux;

         when Mux =>
            -- Only these two legs consume the mux reserve. Time blocked on
            -- the inner call is never passed to Chain.Step as mux work.
            if IPC.At_Phase = Chain.Forwarding and Op = 1 then
               Chain.Step (IPC, Chain.Call, Arg, Elapsed, OK);
               if not OK then return; end if;
               F.Stats (6) := IPC.Remaining;
               B.Control (L, B.Parent, 2, L.Generation, Unit, OK);
               if not OK or L.Mode /= B.Running then return; end if;
               F.Saved (Compiler) (0 .. 1) := (Data, IPC.Root + 1);
               F.Timer := Word'Min (Unit, L.Funds (B.Parent).Left (C.Direct));
               Next := Compiler;
            elsif IPC.At_Phase = Chain.Returning and Op = 2 then
               Chain.Step (IPC, Chain.Reply, Arg, Elapsed, OK);
               if IPC.Remaining = 0 then return; end if;
               if OK then
                  F.Saved (Client) (0 .. 1) := (Data, Arg);
                  F.Stats (14) := Now - S.Called;
                  Next := Client;
               else
                  R (0 .. 1) := (0, 0);
               end if;
            else
               return;
            end if;

         when Compiler =>
            if IPC.At_Phase /= Chain.Working or L.Mode /= B.Running then return; end if;
            if ESR = IRQ and L.Owner = B.Parent then
               -- The original caller armed a one-slice grant. Withdraw it
               -- while keeping BOTH return paths and all three frames.
               B.Stop (L, Elapsed, False);
               B.Control (L, B.Parent, 3, L.Generation, 0, OK);
               if not OK then return; end if;
               S.Parked := Now;
               S.Frozen := L.Funds (B.Parent).Left (C.Root);
               F.Stats (12) := R (32);
               for I in Frame'Range loop
                  Snapshot (I) := R (I);
               end loop;
               Next := Patron;
            elsif ESR = SVC and L.Owner = B.Patron and Op = 2
              and May_Reply (IPC, Who, Arg)
            then
               B.Stop (L, Elapsed, True);
               B.Control (L, B.Patron, 3, L.Generation, 0, OK);
               if not OK then return; end if;
               Chain.Step (IPC, Chain.Reply, Arg, 0, OK);
               if not OK then return; end if;
               F.Stats (7) := IPC.Remaining;
               F.Saved (Mux) (0 .. 1) := (Data, Arg);
               Next := Mux;
            else
               return;
            end if;

         when Patron =>
            if IPC.At_Phase /= Chain.Working then return; end if;
            if Op = 2 then
               -- Even the correct ticket cannot buy the sponsor a reply.
               if May_Reply (IPC, Who, Arg) then return; end if;
               R (0 .. 1) := (0, 0);
            elsif Op = 3 and Arg = 1 then
               B.Control (L, B.Patron, Arg, R (2), Data, OK);
               R (0) := Boolean'Pos (OK);
               if OK then
                  R (1) := L.Generation;
                  Next := Agent;
               end if;
            elsif Op = 6 and Arg = 2 then
               B.Control (L, B.Patron, Arg, R (2), Data, OK);
               if not OK or L.Mode /= B.Running then return; end if;
               for I in Frame'Range loop
                  if F.Saved (Compiler) (I) /= Snapshot (I) then return; end if;
               end loop;
               if L.Funds (B.Patron).Left (C.Spent) /= 0 then return; end if;
               F.Stats (9) := Now - S.Parked;
               F.Stats (10) := S.Frozen - L.Funds (B.Parent).Left (C.Root);
               F.Stats (13) := F.Saved (Compiler) (32);
               F.Timer := Word'Min (Data, L.Funds (B.Patron).Left (C.Direct));
               Next := Compiler;
            else
               return;
            end if;

         when Agent =>
            if IPC.At_Phase /= Chain.Working or L.Mode /= B.Ready
              or L.Owner /= B.Patron then return; end if;
            -- Separate runnable work in the gap. The agent also holds a
            -- test attachment for the client's Cancel_Own grant.
            C.Charge (L.Funds (B.Outsider), C.Sibling, Elapsed);
            if Op = 4 then
               Next := Patron;
            elsif Op = 5 and then Arg in Chain.Slot
              and then Agent_Grants (Arg) = Chain.Cancel_Own
            then
               Chain.Step (IPC, Chain.Cancel, R (2), 0, OK);
               if OK then
                  B.Control (L, B.Patron, 3, L.Generation, 0, OK);
                  if not OK then return; end if;
                  F.Stats (7) := IPC.Remaining;
                  F.Stats (9) := Now - S.Parked;
                  F.Stats (10) := S.Frozen - L.Funds (B.Parent).Left (C.Root);
                  F.Stats (13) := 0;
                  F.Stats (14) := Now - S.Called;
                  F.Saved (Client) (0 .. 1) := (1, 0);
                  Next := Client;
               else
                  R (0) := 0;
               end if;
            else
               return;
            end if;
      end case;
      if Next = Compiler and (IPC.At_Phase /= Chain.Working or L.Mode /= B.Running)
      then return; end if;
      S.Who := Next;
      F.Next := Word (Role'Pos (Next)) * 272;
   end Step;
end Relay;
