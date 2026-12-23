with Canvas; use Canvas;
with Space_Station; use Space_Station;

-- The first execution finishes by itself. On its next execution replay
-- both old messages on this actor's own endpoint after the new Offer.
procedure Brief with SPARK_Mode, Global => (In_Out => Memory) is
   Me : Client;
   Inputs : Directory;
   Ticket, Startup : Word;
   P : Picture;
begin
   Start (Me);
   Startup := Load (Startup_Ticket);
   if Startup / Span = 0 then
      Offer (Me, "first", "px", "Original provider");
   else
      Offer (Me, "second", "px", "Replacement provider");
   end if;
   loop
      Next_Frame (Me, Inputs, Ticket);
      exit when Ticket = 2;
      Clear (P, 16#152531#);
      if Ticket = Span + 1 then
         Write_Item (Output + Description + 8,
                     (Key ("first"), Key ("px"), 0, Explain ("Original provider")));
         Store (Output + Description, 1);
         Emit (1, 99);
      else
         Emit (Ticket, Read (Inputs, "frame"));
      end if;
      Publish (P, Ticket);
   end loop;
end Brief;
