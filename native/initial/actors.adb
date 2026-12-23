package body Actors with SPARK_Mode is
   use type Word;
   procedure Launch (Handle, Mask, Spare, Amount, Arg : Word; R : out Receipt) is
      Id : Word;
   begin
      Create (Handle, Mask, Spare, Amount, Arg, 0, R);
      if R.Code /= Status'Pos (OK) then return; end if;
      Id := R.Value;
      loop
         Run (Id, Amount, R);
         exit when R.Code /= Status'Pos (Paused);
      end loop;
      if R.Code in Status'Pos (OK) | Status'Pos (Expired) | Status'Pos (Fault) then
         Collect (Id, R);
      end if;
   end Launch;

   procedure Emit (C : Word)
     with Import, Convention => C, External_Name => "emit",
          Global => (In_Out => Port), Always_Terminates;

   procedure Put (S : String) is
   begin
      for C of S loop
         Emit (Character'Pos (C));
      end loop;
   end Put;

   procedure Put (N : Word) is
      Buffer : String (1 .. 20) := (others => '0');
      V : Word := N;
   begin
      for I in reverse Buffer'Range loop
         Buffer (I) := Character'Val (48 + V mod 10);
         if V < 10 or I = 1 then
            Put (Buffer (I .. Buffer'Last));
            return;
         end if;
         V := V / 10;
      end loop;
   end Put;
end Actors;
