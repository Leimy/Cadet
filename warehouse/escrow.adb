package body Escrow with SPARK_Mode is
   function Total (Items : Batch) return Word is
      Sum : Word := 0;
      Tail : Boolean := False;
   begin
      for N of Items loop
         if N = 0 then
            Tail := True;
         elsif Tail or else Word (N) > Stock - Sum then
            return Stock + 1;
         else
            Sum := Sum + Word (N);
         end if;
         pragma Loop_Invariant (Sum <= Stock);
      end loop;
      return Sum;
   end Total;

   --  Consecutive numbers let a clerk retry the latest sale before advancing.
   function Check_Order (Orders, Last, Available, Id, Qty : Word) return Word is
     (if Id = 0 or Qty = 0 then Invalid
      elsif Id = Orders then (if Last = Qty then Duplicate else Conflict)
      elsif Id < Orders then Stale
      elsif Id /= Orders + 1 then Conflict
      elsif Qty > Available then Short
      else Applied);

   procedure Station (S : in out Origin; Op, Who, Gen, Id, Qty : Word;
                      Result : out Word; Items : Batch) is
   begin
      Result := Invalid;
      if not Valid (S) then return; end if;
      if Op = 0 then Result := Snapshot; return; end if;
      if Who not in 1 .. Limit or Gen not in 1 .. Limit
        or (Op /= Sell_Here and Id /= 0) then return; end if;
      Result := Stale;
      if Gen /= S.Epoch then
         if Op = Reconcile and S.Held = 0 and Gen + 1 = S.Epoch
           and S.Holder = Who then
            Result := (if Qty = S.Settled and S.Items = Items then Duplicate else Conflict);
         end if;
         return;
      end if;
      case Op is
         when Issue =>
            if S.Epoch = Limit or Qty = 0 then return; end if;
            if S.Held /= 0 then
               Result := (if S.Holder = Who and S.Held = Qty then Duplicate else Conflict);
               return;
            end if;
            if Qty > Stock - S.Sold then Result := Short; return; end if;
            S.Holder := Who;
            S.Held := Qty;
         when Reconcile =>
            if S.Held = 0 or Who /= S.Holder then return; end if;
            if Qty > S.Held then Result := Short; return; end if;
            if S.Epoch = Limit then return; end if;
            if Total (Items) /= Qty then Result := Conflict; return; end if;
            S.Items := Items;
            S.Sold := S.Sold + Qty;
            S.Settled := Qty;
            S.Held := 0;
            S.Epoch := S.Epoch + 1;
         when Sell_Here =>
            Result := Check_Order (S.Orders, S.Last, Stock - S.Sold - S.Held, Id, Qty);
            if Result /= Applied then return; end if;
            S.Sold := S.Sold + Qty;
            S.Orders := Id;
            S.Last := Qty;
         when others => Result := Invalid; return;
      end case;
      Result := Applied;
   end Station;

   procedure Warehouse (W : in out Wallet; Op, Who, Gen, Id, Qty : Word;
                        Result : out Word) is
   begin
      Result := Invalid;
      if not Valid (W) then return; end if;
      if Op = 0 then Result := Snapshot; return; end if;
      if Who not in 1 .. Limit or Gen > Limit
        or (Op /= Sell and Id /= 0) then return; end if;
      Result := Stale;
      if Op = Enroll then
         if Gen /= 0 or Qty /= 0 then return; end if;
         if W.Holder /= 0 then
            Result := (if Who = W.Holder then Duplicate else Conflict);
            return;
         end if;
         W.Holder := Who;
      elsif W.Holder /= Who or Gen = 0 then return;
      elsif Op = Install then
         if Gen <= W.Epoch then
            if Gen = W.Epoch and W.Phase = Active then
               Result := (if W.Granted = Qty then Duplicate else Conflict);
            end if;
            return;
         end if;
         if W.Phase /= Empty or Qty not in 1 .. Stock then return; end if;
         W := (Gen, Who, Active, Qty, 0, 0, 0, (others => 0));
      elsif Gen /= W.Epoch or W.Phase = Empty then return;
      elsif Op = Sell then
         if W.Phase /= Active then Result := Closed; return; end if;
         Result := Check_Order (W.Orders, W.Last, W.Granted - W.Sold, Id, Qty);
         if Result /= Applied then return; end if;
         if Id not in Batch'Range or else W.Items (Id) /= 0 then
            Result := Invalid; return;
         end if;
         W.Items (Id) := Quantity (Qty);
         W.Sold := W.Sold + Qty;
         W.Orders := Id;
         W.Last := Qty;
      elsif Op = Seal and Qty = 0 then
         if W.Phase = Sealed then Result := Duplicate; return; end if;
         if Total (W.Items) /= W.Sold then Result := Invalid; return; end if;
         W.Phase := Sealed;
      elsif Op = Compact and W.Phase = Sealed and Qty = W.Sold then
         W := (Gen, Who, Empty, 0, 0, 0, 0, (others => 0));
      else return;
      end if;
      Result := Applied;
   end Warehouse;
end Escrow;
