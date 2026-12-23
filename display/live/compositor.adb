with Registry;
with Space_Station; use Space_Station;
with Canvas; use Canvas;
procedure Compositor with SPARK_Mode, No_Return, Global => (In_Out => Memory) is
   -- Only this actor can see the issuer. Neither client supplies an
   -- address, surface number or destination in its display list.
   Request : constant Word := 16#400C_5000#;
   Reply   : constant Word := 16#400C_4000#;
   Stride  : constant Word := Word (Index'Last + 1)*8;
   subtype Slot is Registry.Slot;
   Spaces : Registry.State;
   type Tickets is array (Slot) of Word;
   Sent, Shown, Generation, Asked, Life : Tickets := (others => 0);
   type Profiles is array (Slot) of Boolean;
   Uses_Time : Profiles := (True, False);
   Last_Time : Tickets := (others => 86_400);
   Frame : Word := 0;
   Next, Tick, Seconds, Done, V, Current, Requested : Word;
   Good : Boolean;
   Copy : List;
   Report : constant Word := Reply + 32 + 2*Stride;
   -- The issuer appends a destination, a generation-stamped request
   -- number and an eight-byte key only on inspection turns.
   Inspection : constant Word := 1 + 6*8;
   Command, Destination, Id, Name, Length : Word;

   Frame_Name : constant Word := Key ("frame");
   Frames : constant Word := Key ("frames");
   Clock_Name : constant Word := Key ("seconds");
   Seconds_Unit : constant Word := Key ("s");
   Gravity_Name : constant Word := Key ("gravity");
   Acceleration : constant Word := Key ("px/tick2");

   Frame_Info : constant Summary := Explain ("Frames issued to this surface");
   Clock_Info : constant Summary := Explain ("Local seconds since midnight");
   Gravity_Info : constant Summary := Explain ("Downward acceleration per step");

   -- The issuer selects the input profile with the pinned program.
   -- No client can select an input by guessing its name or a port.
   function Bindings (Clock : Boolean; Number, Time : Word) return Directory
     with Post => Bindings'Result (1) = (Frame_Name, Frames, Number, Frame_Info)
       and then Bindings'Result (2) =
         (if Clock then (Clock_Name, Seconds_Unit, Time, Clock_Info)
          else (Gravity_Name, Acceleration, 1, Gravity_Info))
   is
   begin
      return ((Frame_Name, Frames, Number, Frame_Info),
              (if Clock then (Clock_Name, Seconds_Unit, Time, Clock_Info)
               else (Gravity_Name, Acceleration, 1, Gravity_Info)));
   end Bindings;

   procedure Inspect (I : Slot; Source, Target, Token, Lookup, Time : Word) is
      Ack, Data : Word;
   begin
      Ack := Load (Source + Query);
      if Token / Span = Generation (I) and then Token mod Span /= 0 then
         if Token = Asked (I) and then Ack = Token then
            for J in 0 .. Integer (Bytes/8) - 1 loop
               Data := Load (Source + Query + 8 + Word (J)*8);
               Store (Report + 16 + Word (J)*8, Data);
            end loop;
            Store (Report, Word (I) + 1);
            Store (Report + 8, Token);
         elsif Token > Asked (I) and then
           (Ack = Asked (I) or else Asked (I) mod Span = 0)
         then
            -- A query never advances animation or replaces a drawing.
            Asked (I) := Token;
            Write (Target + Query + 16, Bindings (Uses_Time (I), Sent (I) mod Span, Time));
            Store (Target + Query + 8, Lookup);
            Store (Target + Query, Token);
            Signal (I);
         end if;
      end if;
   end Inspect;
begin
   Store (Reply, 1);
   loop
      -- Issuer-only controls are independent of a pending picture. A
      -- restart wakes the new client even if the old one parked its bell.
      for I in Slot loop
         Current := Load (Request + 2048 + Word (I)*8);
         if Current / 2 > Life (I) then
            Uses_Time (I) := Current mod 2 = 1;
            Current := Current / 2;
            Life (I) := Current;
            Registry.Advance (Spaces, I, Current);
            Generation (I) := Current / 2;
            Sent (I) := Generation (I) * Span;
            Shown (I) := Sent (I);
            Asked (I) := Sent (I);
            for K in Index loop
               Store (Reply + 32 + Word (I)*Stride + Word (K)*8, 0);
            end loop;
            Store (Reply + 32 + Word (I)*Stride, Sent (I));
            Last_Time (I) := 86_400;
            if Current mod 2 = 0 then Signal (I); end if;
         end if;
         Registry.Collect_Offer (Spaces, I, (if I = 0 then Input else 16#400B_3000#));
      end loop;
      Next := Load (Request);
      if Next = Frame + 1 then
         Tick := Load (Request + 16);
         Seconds := Tick mod 86_400;
         Command := Load (Request + 8);
         Length := 2*Stride;
         Destination := 0;
         if Command = Inspection then
            Destination := Load (Request + 40);
            Length := Length + 16 + Bytes;
            for J in 0 .. Integer (Bytes/8) + 1 loop
               Store (Report + Word (J)*8, 0);
            end loop;
         end if;
         for I in Slot loop
            declare
               Source : constant Word := (if I = 0 then Input else 16#400B_3000#);
               Target : constant Word := (if I = 0 then Output else 16#400B_2000#);
               View   : constant Word := Reply + 32 + Word (I)*Stride;
            begin
               Done := Load (Source);
               Requested := Load (Request + 24 + Word (I)*8);
               if Life (I) mod 2 = 0 and then Destination = Word (I) + 1 and then Requested = Generation (I) then
                  Id := Load (Request + 48);
                  Name := Load (Request + 56);
                  Inspect (I, Source, Target, Id, Name, Seconds);
               end if;
               -- The first request of a new execution need not wait for
               -- the retired client's final reply. Never copy that reply.
               if Life (I) mod 2 = 0 and then (Done = Sent (I) or else Sent (I) mod Span = 0) then
                  if Done = Sent (I) and then Done /= Shown (I) then
                     Good := True;
                     for K in Index loop
                        V := Load (Source + Word (K)*8);
                        Copy (K) := V;
                        Good := Good and Valid (V);
                     end loop;
                     if Good then
                        for K in Index loop
                           Store (View + Word (K)*8, Copy (K));
                        end loop;
                        Registry.Collect_Result (Spaces, I, Source, Done);
                        Store (View, Done);
                     end if;
                     Shown (I) := Done;
                  end if;
                  -- Never wait for a client. Issue at most one ticket per
                  -- page and keep the last complete list until it returns.
                  if Requested = Generation (I) and then Sent (I) mod Span < Span - 1
                    and then (Tick / 86_400 and 2**I) /= 0 and then
                    (not Uses_Time (I) or else Last_Time (I) /= Seconds)
                  then
                     Last_Time (I) := Seconds;
                     Sent (I) := Sent (I) + 1;
                     Write (Target + 8, Bindings (Uses_Time (I), Sent (I) mod Span, Seconds));
                     Store (Target, Sent (I));
                     Signal (I);
                  end if;
               end if;
            end;
         end loop;
         -- The issuer reads the second half of the reply page for a
         -- Space snapshot, leaving the last complete pictures intact.
         if Destination in 3 .. 4 then
            Id := Load (Request + 48);
            if Destination = 3 then
               Registry.Snapshot (Spaces.Station, Reply + 2048, Destination, Id);
            else
               Registry.Snapshot (Spaces.Outputs, Reply + 2048, Destination, Id);
            end if;
            Length := 2**16 + Registry.Snapshot_Bytes;
         end if;
         Frame := Next;
         Store (Reply + 24, Length);
         Store (Reply + 16, Frame);
         Store (Reply + 8, Frame);
      else
         Sleep;
      end if;
   end loop;
end Compositor;
