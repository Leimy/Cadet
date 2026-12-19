package body Dispatch with SPARK_Mode is
   function Next_Epoch (Last : Word) return Word is
     (if Last = Word'Last then 0 else Last + 1);

   function Applies (Notice, Active : Word) return Word is
     (if Notice /= 0 and Notice = Active then 1 else 0);

   function Offer (L : out Loan; Id, Funding, Grant : Word) return Word is
      OK : Boolean;
   begin
      L := ((0, 0, 0, 0, 0), Id, 0);
      if Id not in 1 .. 3 or Funding /= Id + 1 or Grant not in 1 .. 2 ** 31 - 1
      then return 0; end if;
      L.Money.Available := Grant;
      Lend (L.Money, Grant, OK);
      return (if OK then 1 else 0);
   end Offer;

   function Withdraw (L : in out Loan; Caller, Key : Word) return Word is
      Ignored : Word;
      OK : Boolean;
   begin
      if not Live (L) or Caller /= L.Id or Key /= L.Money.Key or L.Used /= 0
      then return 0; end if;
      Collect (L.Money, Key, Canceled, 0, 0, Ignored, OK);
      pragma Assert (OK);
      return 1;
   end Withdraw;

   function Select_Slice (L : Loan; Owner : in out Word; Quantum : Word)
                          return Word is
   begin
      if not Live (L) or (Owner /= 0 and Owner /= L.Id) or Quantum = 0
      then return 0; end if;
      Owner := L.Id;
      return Word'Min (Quantum, L.Money.Held - L.Used);
   end Select_Slice;

   function Stop (L : in out Loan; Owner : in out Word;
                  Elapsed, Reply_Tag : Word) return Word is
      Ignored : Word;
      OK : Boolean;
   begin
      if not Live (L) or Owner /= L.Id or
        (Reply_Tag /= 0 and Reply_Tag /= L.Id)
      then return 0; end if;
      L.Used := L.Used + Word'Min (Elapsed, L.Money.Held - L.Used);
      if L.Used < L.Money.Held and Reply_Tag = 0 then return 1; end if;
      declare
         Exhausted : constant Boolean := L.Used = L.Money.Held;
      begin
         Collect (L.Money, L.Money.Key, (if Exhausted then Canceled else Replied),
                  L.Used, 0, Ignored, OK);
         pragma Assert (OK);
         if Exhausted then return 3; end if;
         Owner := 0;
         return 2;
      end;
   end Stop;
end Dispatch;
