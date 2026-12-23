with Canvas; use Canvas;
with Space_Station; use Space_Station;
with Guest_Spaces;

-- Two instances of the same Space. A service description changes on
-- publication or retirement. Observations can change every frame.
package Registry with SPARK_Mode is
   subtype Slot is Integer range 0 .. 1;
   package Records is new Guest_Spaces (Slot, Binding, Missing);
   type State is record
      Station, Outputs : Records.Space;
   end record;
   procedure Advance (S : in out State; I : Slot; Life : Word);
   procedure Collect_Offer (S : in out State; I : Slot; Source : Word)
     with Global => (Input => Memory);
   procedure Collect_Result (S : in out State; I : Slot; Source, Ticket : Word)
     with Global => (Input => Memory);

   -- One consistent reply contains the base and the ordered suffix.
   Event_Bytes : constant Word := 32 + Bytes / 2;
   Snapshot_Bytes : constant Word := 48 + (2 + Records.Capacity) * Event_Bytes;
   procedure Snapshot (S : Records.Space; Address, Channel, Request : Word)
     with Global => (In_Out => Memory);
end Registry;
