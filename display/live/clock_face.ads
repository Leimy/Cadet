with Canvas; use Canvas;

generic
   UTC : Boolean;
procedure Clock_Face (P : out Picture; T : Integer)
  with SPARK_Mode, Pre => T in 0 .. 86_399, Global => null;
