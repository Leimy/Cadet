with Tiles;

--  One half of the image per scene. Both panels share the same stage.
package Rays with Pure, SPARK_Mode is
   subtype Light_Position is Natural range 0 .. 12;
   subtype Camera_Distance is Natural range 7 .. 12;
   procedure Paint (Index : Tiles.Stripe; Light : Light_Position;
                    Camera : Camera_Distance; Pixels : out Tiles.Rectangle)
     with Global => null,
          Post => (for all I in Pixels'Range => Tiles.Word'Pos (Pixels (I)) < 2 ** 60);
end Rays;
