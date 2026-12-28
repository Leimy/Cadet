--  The Linda client's application actor sees only a private copy of a
--  datagram. Complete a tile result before the UDP actor transmits it.
package Tiles with Pure, SPARK_Mode is
   type Word is mod 2 ** 64 with Size => 64;
   type Packet is array (1 .. 1472) of Character with Convention => C;
   subtype Stripe is Natural range 0 .. 239;
   subtype Checksum is Natural range 0 .. 7680 * 24 * 600;
   function Render (Index : Stripe) return Checksum with Global => null;

   --  Ten 6-bit palette indices per word. One tile fits one 1 KiB lane.
   type Rectangle is array (0 .. 127) of Word;
   procedure Paint (Index : Stripe; Pixels : out Rectangle)
     with Global => null,
          Post => (for all I in Pixels'Range => Pixels (I) < 2 ** 60);

   procedure Complete (Data : in out Packet; Length : Word; Used : out Word)
     with Export, Convention => C, External_Name => "complete_tile",
          Global => null, Pre => Length <= Packet'Length,
          Post => Used <= Packet'Length and
            (if Used /= Length then
               Length >= 37 and Used > Length and
               (for all I in Data'Range =>
                 (if Word (I) <= Length then Data (I) = Data'Old (I))));
end Tiles;
