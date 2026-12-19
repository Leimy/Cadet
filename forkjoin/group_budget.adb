package body Group_Budget with SPARK_Mode is
   procedure Charge (G : in out Group; P : in out Slice; Key, Elapsed : Word) is
      Cost : constant Word := Word'Min (Elapsed, P.Left);
   begin
      if Can_Run (G, P, Key) then
         C.Charge (G.Funds, C.Direct, Cost);
         P.Left := P.Left - Cost;
      end if;
   end Charge;

   procedure Complete (G : in out Group; P : in out Slice;
                       Key, Value : Word; OK : out Boolean) is
      L : C.Book renames G.Funds;
   begin
      OK := Live (G, P, Key) and P.Left <= L.Left (C.Direct)
        and not L.Forwarded
        and (G.Done + 1 /= G.Width or P.Left = L.Left (C.Direct));
      if not OK then return; end if;
      -- Settle this slice once. On the final completion the only
      -- outstanding ticks belong to this worker.
      G.Done := G.Done + 1;
      if G.Done = G.Width then
         C.Revoke (L, Key, OK);
         G.State := Joined;
      else
         L.Left (C.Direct) := L.Left (C.Direct) - P.Left;
         L.Left (C.Root) := L.Left (C.Root) + P.Left;
      end if;
      P := (Key, 0, True, Value);
   end Complete;

   procedure Cancel (G : in out Group; Who : Actor; Key, Id : Word; OK : out Boolean) is
   begin
      OK := G.State = Active and Has (Who, Id, Cancel_Own) and C.Live (G.Funds, Key);
      if OK then
         C.Revoke (G.Funds, Key, OK);
         G.State := Canceled;
      end if;
   end Cancel;
end Group_Budget;
