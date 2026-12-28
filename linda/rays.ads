with Tiles;

--  One half of the image per scene. Each tile receives an immutable snapshot.
package Rays with Pure, SPARK_Mode is
   subtype Light_Position is Natural range 0 .. 12;
   subtype Camera_Distance is Natural range 7 .. 12;
   --  One read-only panel page per tile. Each nonnegative code packs
   --  biased X, Y, biased Z (14 bits each), radius - 1 (12 bits), then
   --  a base-three material digit. See mac/geometry.lua.
   Max_Objects : constant := 256;
   subtype Object_Count is Natural range 0 .. Max_Objects;
   subtype Code is Long_Long_Integer range 0 .. 3 * 2 ** 54 - 1;
   type Object_List is array (1 .. Max_Objects) of Code;
   procedure Paint (Index : Tiles.Stripe; Light : Light_Position;
                    Camera : Camera_Distance; Codes : Object_List;
                    Count : Object_Count; Pixels : out Tiles.Rectangle;
                    Linear : Boolean := False)
     with Global => null,
          Post => (for all I in Pixels'Range => Tiles.Word'Pos (Pixels (I)) < 2 ** 60);
end Rays;
