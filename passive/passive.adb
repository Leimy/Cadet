package body Passive with SPARK_Mode is
   procedure Init (L : out Lane; Id, Hz, Grant : Word) is
   begin
      L := ((0, Word'Min (Hz * 10, Ticks'Last), 0, 0, 0),
            Id, Hz, Grant, 0, 0, 0, 0, Idle);
   end Init;

   function Offer (L : in out Lane; Endpoint, Funding, Now : Word) return Word is
      OK : Boolean;
   begin
      if not Valid_Lane (L) or L.State /= Idle or Endpoint /= 1
        or Funding /= 2 + L.Id or L.Money.Key >= 2 ** 60 - 1
      then return 0; end if;
      Lend (L.Money, L.Grant, OK);
      if not OK then return 0; end if;
      L.Frozen := L.Money.Spent;
      L.Posted := Now;
      L.State := Waiting;
      return L.Money.Key;
   end Offer;

   function Bind (L : in out Lane; Key, Rank, Now : Word) return Word is
   begin
      if not Valid_Lane (L) or L.State /= Waiting or L.Money.Key /= Key
        or Rank not in 1 .. 2 then return 0; end if;
      L.Waited := L.Waited + (Now - L.Posted);
      if Rank = 1 then L.Wins := L.Wins + 1; end if;
      L.State := Running;
      return L.Money.Held;
   end Bind;

   function Finish (L : in out Lane; Tag, Elapsed, Code, Now : Word) return Word is
      Cost : Word := 0;
      OK : Boolean;
      Ignored : Word;
   begin
      if not Valid_Lane (L) or Tag /= Token (L) then return 0; end if;
      if Code in 0 .. 1 and L.State = Running then
         Cost := Word'Min (Elapsed, L.Grant);
         if Code = Status'Pos (Expired) and Cost /= L.Grant then return 0; end if;
      elsif Code /= Status'Pos (Busy) or L.State /= Waiting then
         return 0;
      end if;
      Collect (L.Money, L.Money.Key, (if Code = 0 then Replied else Canceled),
               Cost, 0, Ignored, OK);
      if not OK then return 0; end if;
      if Code = Status'Pos (Busy) then L.Waited := L.Waited + (Now - L.Posted); end if;
      L.State := Idle;
      return 1;
   end Finish;

   procedure Summarize (L : Lane; Result : out Report) is
   begin
      Result := (L.Hz, L.Grant, L.Money.Spent, L.Money.Available,
                 L.Money.Wakes, L.Wins, L.Waited, L.Money.Held);
   end Summarize;
end Passive;
