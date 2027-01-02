with Web_Packets; use Web_Packets;
package Web_Sites with SPARK_Mode is
   type Snapshot is record
      Revision : Word;
      Length : Natural range 0 .. 320;
      HTML : String (1 .. 320);
   end record;
   Blank : constant Snapshot := (0, 0, (others => ' '));
   --  Eight connections can retain at most eight distinct revisions.
   --  The ninth cell can always replace the head, even if all eight pin.
   subtype Handle is Natural range 0 .. Slot'Last + 1;
   subtype Cell is Handle range 1 .. Handle'Last;
   type Pool is array (Cell) of Snapshot;
   type Readers is array (Slot) of Handle;
   type State is record
      Pages : Pool := (others => Blank);
      Head : Cell := 1;
      Pins : Readers := (others => 0);
   end record;

   function Held (S : State; I : Cell) return Boolean is
     (for some J in Slot => S.Pins (J) = I);

   procedure Publish (S : in out State; P : Packet; Revision : Word; Accepted : out Word)
     with Post => (if Accepted = 0 then S = S'Old
                   else S.Pages (S.Head).Revision = Accepted
                     and Accepted = Revision and Accepted > S'Old.Pages (S'Old.Head).Revision
                     and S.Pins = S'Old.Pins
                     and (for all I in Cell =>
                            (if Held (S, I) then S.Pages (I) = S'Old.Pages (I))));
end Web_Sites;
