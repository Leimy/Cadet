package body Grants with SPARK_Mode is
   function Deposit (Epoch, Seen, Previous, Amount, Total : Word) return Word is
     (if Seen /= Epoch or Epoch not in 1 .. Last_Epoch then Stale
      elsif Amount not in 1 .. Max_Deposit then Conflict
      elsif Previous = Amount then Duplicate
      elsif Previous /= 0 then Conflict
      elsif Total > Max_Credit - Amount then Full
      else Funded);

   function Outcome (Epoch, Seen, Sealed, Previous, Amount : Word) return Word is
     (if Epoch not in 1 .. Last_Epoch or Seen not in 1 .. Last_Epoch
        or Amount not in 1 .. Max_Deposit then Unknown
      elsif Seen > Epoch then Future
      elsif Seen < Epoch and Sealed /= 1 then Unknown
      elsif Previous = Amount then Committed
      elsif Previous /= 0 then Mismatch
      elsif Seen < Epoch then Not_Committed
      else Still_Open);

   function May_Forget (Epoch, Seen : Word) return Word is
     (if Seen > 0 and Seen < Epoch and Epoch <= Last_Epoch then 1 else 0);

   function Phase_Of (Ticket, Recipient, Open, Refunded : Word) return Word is
     (if Ticket /= 1 then Immediate
      elsif Recipient /= 0 then Assigned
      elsif Open = 1 and Refunded = 0 then Held
      elsif Open = 0 and Refunded = 1 then Released
      else Lost);

   function Decide
     (Op, Epoch, Seen, Phase, Matches, Blocked, Available, Cost : Word)
      return Word
   is
   begin
      if Seen /= Epoch or Epoch not in 1 .. Last_Epoch then
         return Stale;
      elsif Op = Compact then
         if Blocked /= 0 then
            return Busy;
         elsif Epoch = Last_Epoch then
            return Full;
         end if;
         return Compacted;
      elsif Cost not in 1 .. 250_000_000 then
         return Conflict;
      elsif Op in Direct | Reserve then
         if Phase /= Vacant then
            if Matches /= 1 then
               return Conflict;
            elsif (Op = Direct and Phase = Immediate)
              or (Op = Reserve and Phase = Held)
            then
               return Duplicate;
            elsif Op = Reserve and Phase in Assigned | Released | Lost then
               return Consumed;
            end if;
            return Conflict;
         elsif Op = Direct and Blocked /= 0 then
            return Active;
         elsif Cost > Available then
            return Unfunded;
         end if;
         return (if Op = Reserve then Reserved else Funded);
      elsif Op in Give | Surrender then
         if Phase = Vacant then
            return Stale;
         elsif Phase /= Held then
            if Matches = 1 and
              ((Op = Give and Phase = Assigned)
               or (Op = Surrender and Phase = Released))
            then
               return Duplicate;
            end if;
            return Consumed;
         elsif Matches /= 1 then
            return Conflict;
         elsif Op = Surrender then
            return Returned;
         elsif Blocked /= 0 then
            return Active;
         end if;
         return Funded;
      end if;
      return Conflict;
   end Decide;

   function Handoff
     (Op, Decision, Pending, Matches, Blocked, Claim, Id : Word) return Word
   is
      Retry : constant Boolean :=
        Op in Direct | Give and Decision = Duplicate
        and Pending = 1 and Matches = 1;
   begin
      if Claim /= 0 then
         return (if Retry and Claim = Id and Blocked = 0 then Funded else Stale);
      elsif Decision = Funded then
         return (if Op in Direct | Give and Pending = 0 and Blocked = 0
                 then Prepared else Conflict);
      elsif Retry then
         return (if Blocked = 0 then Prepared else Active);
      elsif Op = Reserve and Decision = Consumed and Pending = 1 and Matches = 1 then
         --  The owner lost its handle. Recover the original ticket,
         --  still bound to the original recipient, never a fresh hold.
         return Duplicate;
      elsif Decision = Prepared then
         return Conflict;
      end if;
      return Decision;
   end Handoff;

   function Advance (Epoch : Word) return Word is
     (if Epoch in 1 .. Last_Epoch - 1 then Epoch + 1 else Epoch);
end Grants;
