package body Leases with SPARK_Mode is
   procedure Stop (B : in out C.Book; S : in out Slice; Key, Elapsed : Word;
                   Returning : Boolean; OK : out Boolean) is
      Cost : constant Word := Word'Min (Elapsed, S.Left);
   begin
      OK := Runnable (B, S, Key);
      if not OK then return; end if;
      C.Charge (B, C.Direct, Cost);
      S.Left := S.Left - Cost;
      if Returning then
         B.Left (C.Direct) := B.Left (C.Direct) - S.Left;
         B.Left (C.Root) := B.Left (C.Root) + S.Left;
         S := (0, 0);
      end if;
   end Stop;

   procedure Reserve (B : in out C.Book; S : in out Slice; Key : Word; OK : out Boolean) is
   begin
      OK := Runnable (B, S, Key) and B.Left (C.Sibling) = 0;
      if not OK then return; end if;
      B.Left (C.Sibling) := S.Left;
      B.Left (C.Direct) := B.Left (C.Direct) - S.Left;
      S := (0, 0);
   end Reserve;

   procedure Settle (B : in out C.Book; Key, Elapsed : Word; OK : out Boolean) is
   begin
      OK := not B.Open and Key /= 0 and B.Epoch = Key + 1 and B.Left (C.Sibling) > 0;
      if not OK then return; end if;
      C.Charge (B, C.Sibling, Elapsed);
      B.Left (C.Root) := B.Left (C.Root) + B.Left (C.Sibling);
      B.Left (C.Sibling) := 0;
   end Settle;
end Leases;
