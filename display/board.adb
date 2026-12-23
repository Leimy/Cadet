package body Board with SPARK_Mode is
   procedure Provision (T : in out Tables; Base, Mode : Word) is
      Device : constant Word := (RW - 2) or 4; -- L2 block, MAIR index 1
   begin
      T (First (Base) + 2) := 0; -- no shared EL0 code
      -- PCI bus 0 ECAM and BAR window on the 9vz board.
      T (512) := (if Mode = 2 then 16#4000_0000# or Device else 0);
      T (640) := (if Mode = 2 then 16#5000_0000# or Device else 0);
      for I in Extension loop
         T (First (Base) + I) := Extension_Page (Base, Mode, I);
         pragma Loop_Invariant (T (First (Base) + 2) = 0);
         pragma Loop_Invariant (if Mode = 1 then T (512) = 0 and T (640) = 0);
         pragma Loop_Invariant (for all J in Extension'First .. I =>
           T (First (Base) + J) = Extension_Page (Base, Mode, J));
      end loop;
   end Provision;
end Board;
