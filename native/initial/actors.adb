package body Actors with SPARK_Mode is
   use type Word;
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
