with Pages; use Pages;
package Board with SPARK_Mode is
   subtype Extension is Natural range 16 .. 47;
   RX : constant Word := Leaf or Readonly or User or Non_Global or PXN;
   RW : constant Word := Leaf or User or Non_Global or PXN or UXN;
   function First (Base : Word) return Natural is
     (1024 + Natural (Base / Page_Size mod Entries));
   function Extension_Page (Base, Mode : Word; I : Extension) return Word is
     (if (Mode = 1) /= (I < 24) then 0
      else (Base + Word (I * Page_Size)) or (if I < 32 then RX else RW));

   procedure Provision (T : in out Tables; Base, Mode : Word)
     with Export, Convention => C, External_Name => "provision", Global => null,
       Pre => Base in 16#7000_0000# .. 16#701C_0000# and Mode in 1 .. 2,
       Post => T (First (Base) + 2) = 0
         and (if Mode = 1 then T (512) = 0 and T (640) = 0)
         and (for all I in Extension =>
           T (First (Base) + I) = Extension_Page (Base, Mode, I));
end Board;
