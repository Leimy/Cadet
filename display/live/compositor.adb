with Canvas; use Canvas;
procedure Compositor with SPARK_Mode, No_Return, Global => (In_Out => Memory) is
   -- Only this actor can see the issuer. Neither client supplies an
   -- address, surface number or destination in its display list.
   Request : constant Word := 16#400C_5000#;
   Reply   : constant Word := 16#400C_4000#;
   Stride  : constant Word := Word (Index'Last + 1)*8;
   subtype Slot is Integer range 0 .. 1;
   type Tickets is array (Slot) of Word;
   Sent, Shown, Generation : Tickets := (others => 0);
   Last_Time : Word := 86_400;
   Frame : Word := 0;
   Next, Tick, Seconds, Done, V, Current, Requested : Word;
   Good : Boolean;
   Copy : List;
begin
   Store (Reply, 1);
   loop
      -- Issuer-only controls are independent of a pending picture. A
      -- restart wakes the new client even if the old one parked its bell.
      for I in Slot loop
         Current := Load (Request + 2048 + Word (I)*8);
         if Current > Generation (I) then
            Generation (I) := Current;
            Sent (I) := Current * Span;
            Shown (I) := Sent (I);
            for K in Index loop
               Store (Reply + 32 + Word (I)*Stride + Word (K)*8, 0);
            end loop;
            Store (Reply + 32 + Word (I)*Stride, Sent (I));
            if I = 0 then Last_Time := 86_400; end if;
            Signal (I);
         end if;
      end loop;
      Next := Load (Request);
      if Next = Frame + 1 then
         Tick := Load (Request + 16);
         Seconds := Tick mod 86_400;
         for I in Slot loop
            declare
               Source : constant Word := (if I = 0 then Input else 16#400B_3000#);
               Target : constant Word := (if I = 0 then Output else 16#400B_2000#);
               View   : constant Word := Reply + 32 + Word (I)*Stride;
            begin
               Done := Load (Source);
               Requested := Load (Request + 24 + Word (I)*8);
               -- The first request of a new execution need not wait for
               -- the retired client's final reply. Never copy that reply.
               if Done = Sent (I) or else Sent (I) mod Span = 0 then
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
                        Store (View, Done);
                     end if;
                     Shown (I) := Done;
                  end if;
                  -- Never wait for a client. Issue at most one ticket per
                  -- page and keep the last complete list until it returns.
                  if Requested = Generation (I) and then Sent (I) mod Span < Span - 1
                    and then (Tick / 86_400 and 2**I) /= 0 and then
                    (I = 1 or else Last_Time /= Seconds)
                  then
                     if I = 0 then
                        Last_Time := Seconds;
                     end if;
                     Sent (I) := Sent (I) + 1;
                     Store (Target + 8, Seconds);
                     Store (Target, Sent (I));
                     Signal (I);
                  end if;
               end if;
            end;
         end loop;
         Frame := Next;
         Store (Reply + 24, 2*Stride);
         Store (Reply + 16, Frame);
         Store (Reply + 8, Frame);
      else
         Sleep;
      end if;
   end loop;
end Compositor;
