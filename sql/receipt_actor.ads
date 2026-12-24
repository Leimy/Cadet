with System;
with Grants; use Grants;
with Receipt_Store; use Receipt_Store;
package Receipt_Actor with SPARK_Mode, Preelaborate is
   --  Existing private book lane, measured in bytes. Slot 23 has a
   --  64-byte suffix already. A zero target keeps the old command.
   type Envelope is record
      Slot, Ms : Word;
      Payer, Ref : Name;
      Epoch, Target : Word;
      Actor : Name;
      Last_Ticks : Word;
   end record;
   for Envelope use record
      Slot at 0 range 0 .. 63;
      Ms at 8 range 0 .. 63;
      Payer at 16 range 0 .. 327;
      Ref at 57 range 0 .. 327;
      Epoch at 272 range 0 .. 63;
      Target at 280 range 0 .. 63;
      Actor at 288 range 0 .. 327;
      Last_Ticks at 368 range 0 .. 63;
   end record;
   for Envelope'Size use 376 * 8;
   type Response is record
      Status, Count, Ms, Epoch, Code : Word;
      Ref : Name;
   end record;
   for Response use record
      Status at 0 range 0 .. 63;
      Count at 8 range 0 .. 63;
      Ms at 40 range 0 .. 63;
      Epoch at 216 range 0 .. 63;
      Code at 224 range 0 .. 63;
      Ref at 232 range 0 .. 327;
   end record;
   for Response'Size use 280 * 8;
   procedure Book (DB : System.Address; Input : access Envelope; Output : access Response)
     with Export, Convention => C, External_Name => "book";
end Receipt_Actor;
