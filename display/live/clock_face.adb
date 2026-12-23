procedure Clock_Face (P : out Picture; T : Integer) with SPARK_Mode is
   Primary : constant RGB := (if UTC then 16#91DDFF# else 16#BAFAD8#);
   type Masks is array (0 .. 9) of Word;
   Segments : constant Masks := (63, 6, 91, 79, 102, 109, 125, 7, 127, 111);
   procedure Digit (X, D : Integer; Glow : RGB)
     with Pre => X in 0 .. 336 and D in 0 .. 9 is
      Mask : constant Word := Segments (D);
      function Ink (Bit : Word) return RGB is
        (if (Mask and Bit) /= 0 then Glow else 16#193F43#);
   begin
      Box (P, X+6,  71, 32,  7, Ink (1));
      Box (P, X+37, 78,  7, 34, Ink (2));
      Box (P, X+37,121,  7, 34, Ink (4));
      Box (P, X+6, 155, 32,  7, Ink (8));
      Box (P, X,   121,  7, 34, Ink (16));
      Box (P, X,    78,  7, 34, Ink (32));
      Box (P, X+6, 113, 32,  7, Ink (64));
   end Digit;
begin
   Clear (P, (if UTC then 16#101F3B# else 16#0B292F#));
   Box (P, 24, 36, 336, 2, 16#29565A#);
   Box (P, 24, 35, 1 + (T * 335) / 86_400, 4, (if UTC then Primary else 16#50CCA9#));
   Digit (20, T / 36_000, Primary);
   Digit (73, T / 3600 mod 10, Primary);
   Digit (143, T / 600 mod 6, Primary);
   Digit (196, T / 60 mod 10, Primary);
   Digit (266, T / 10 mod 6, 16#FFBB74#);
   Digit (319, T mod 10, 16#FFBB74#);
   for I in 0 .. 1 loop
      Disc (P, 130 + 123*I, 100, 4, 16#639793#);
      Disc (P, 130 + 123*I, 133, 4, 16#639793#);
   end loop;
   for I in 0 .. 11 loop
      Box (P, 25+28*I, 196, 25, 6,
           (if I <= (T mod 60)/5 then 16#FFBB74# else 16#29565A#));
   end loop;
end Clock_Face;
