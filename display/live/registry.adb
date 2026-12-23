package body Registry with SPARK_Mode is
   use type Records.Number;

   procedure Advance (S : in out State; I : Slot; Life : Word) is
   begin
      Records.Advance (S.Station, I, Records.Number (Life));
      Records.Advance (S.Outputs, I, Records.Number (Life));
   end Advance;

   -- Reject malformed text on the publishing channel before committing.
   function Valid_Text (Parts : Summary; Name, Unit : Boolean) return Boolean is
      B, Remaining : Word;
      Ended : Boolean := False;
   begin
      for V of Parts loop
         Remaining := V;
         for I in 0 .. 7 loop
            B := Remaining mod 256;
            Remaining := Remaining / 256;
            if B = 0 then
               Ended := True;
            elsif Ended or else B not in 32 .. 126 then
               return False;
            elsif (Name or Unit) and then B not in 97 .. 122 and then B not in 48 .. 57
              and then B /= (if Name then 45 else 47)
            then
               return False;
            end if;
         end loop;
      end loop;
      return Parts (1) /= 0 and then (not Name or else Parts (1) mod 256 in 97 .. 122);
   end Valid_Text;

   procedure Collect_Offer (S : in out State; I : Slot; Source : Word) is
      Stamp, Confirm : Word;
      Item : Binding;
   begin
      Stamp := Load (Source + Description);
      if Stamp mod Span = 1 and then Records.Accepts (S.Station, I, Records.Number (Stamp)) then
         Fetch_Item (Source + Description + 8, Item);
         Confirm := Load (Source + Description);
         if Confirm = Stamp and then Item.Value = 0
           and then Valid_Text ((1 => Item.Name, others => 0), True, False)
           and then Valid_Text ((1 => Item.Unit, others => 0), False, True)
           and then Valid_Text (Item.Purpose, False, False)
         then
            Records.Publish (S.Station, I, Records.Number (Stamp), Item);
         end if;
      end if;
   end Collect_Offer;

   procedure Collect_Result (S : in out State; I : Slot; Source, Ticket : Word) is
      Service : Records.Event renames S.Station.Current (I);
      Stamp : Word;
      Item : Binding;
   begin
      Stamp := Load (Source + Observation);
      if Stamp = Ticket and then Records.Present (Service)
        and then Word (Service.Stamp) / Span = Ticket / Span
      then
         Item := Service.Data;
         Item.Value := Load (Source + Observation + 8);
         Records.Publish (S.Outputs, I, Records.Number (Ticket), Item);
      end if;
   end Collect_Result;

   procedure Send (Address : Word; E : Records.Event) is
   begin
      Store (Address, Word (E.Owner) + 1);
      Store (Address + 8, Records.Action'Pos (E.Kind));
      Store (Address + 16, Word (E.Version));
      Store (Address + 24, Word (E.Stamp));
      Write_Item (Address + 32, E.Data);
   end Send;

   procedure Snapshot (S : Records.Space; Address, Channel, Request : Word) is
      A : Word := Address + 48;
   begin
      Store (Address, Channel);
      Store (Address + 8, Request);
      Store (Address + 16, Word (S.Cut));
      Store (Address + 24, Word (S.Cursor));
      for I in Slot loop
         Store (Address + 32 + 8*Word (I), Word (S.Life (I)));
         Send (A, S.Base (I));
         A := A + Event_Bytes;
      end loop;
      for J in Records.Position loop
         Send (A, S.Log (Records.Position ((S.Cut + Records.Number (J)) mod Records.Capacity)));
         A := A + Event_Bytes;
      end loop;
   end Snapshot;
end Registry;
