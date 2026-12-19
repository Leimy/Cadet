with Keel; use Keel;
with Credit; use Credit;

--  Proof only. Any elapsed interval, including a timer arriving arbitrarily
--  late, and any nonzero starting epoch, including the final incarnation.
procedure Reuse (Generation, Elapsed : Word)
  with SPARK_Mode, Global => null, Pre => Generation /= 0
is
   B : Book := ((80, 0, 0, 20, 0), Generation, False, False);
   OK : Boolean;
   Paid : constant Word := Word'Min (25, Elapsed);
begin
   Issue (B, 40, OK);
   pragma Assert (OK);
   Delegate (B, Generation, 25, OK);
   pragma Assert (OK);
   Charge (B, Nested, Elapsed);
   Revoke (B, Generation, OK);
   pragma Assert (OK and B.Left = (80 - Paid, 0, 0, 20, Paid));

   Revoke (B, Generation, OK);
   pragma Assert (not OK and B.Left (Root) = 80 - Paid);
   Issue (B, 10, OK);
   if Generation = Word'Last then
      pragma Assert (not OK and B.Epoch = 0 and not B.Open);
   else
      pragma Assert (OK and B.Epoch = Generation + 1);
      Delegate (B, Generation, 1, OK);
      pragma Assert (not OK);
      Revoke (B, Generation, OK);
      pragma Assert (not OK and Live (B, Generation + 1)
                     and B.Left = (70 - Paid, 10, 0, 20, Paid));
   end if;
end Reuse;
