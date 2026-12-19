package Pages with SPARK_Mode, Pure is
   type Word is mod 2 ** 64;
   Page_Size : constant := 4096;
   Entries   : constant := 512;
   subtype Page is Natural range 0 .. 15;
   subtype Slot is Natural range 0 .. 3 * Entries - 1;
   type Tables is array (Slot) of Word
     with Convention => C, Component_Size => 64;

   --  One root per domain. Mode 0 shares both stacks, 1 and 2 isolate them.
   function Root (Base, Mode : Word) return Word is
     (Base + (if Mode = 2 then 13 else 10) * Page_Size);

   --  Valid L3 page, inner shareable, access flag, MAIR index 0.
   Leaf     : constant Word := 16#703#;
   User     : constant Word := 2 ** 6;
   Readonly : constant Word := 2 ** 7;
   Non_Global  : constant Word := 2 ** 11; -- nG, tagged by ASID
   PXN      : constant Word := 2 ** 53;
   UXN      : constant Word := 2 ** 54;
   function Flags (P : Page; Mode : Word) return Word
     with Pre => Mode <= 2,
       Post =>
         (if P in 8 .. 9 and then Mode /= 0 and then Mode /= Word (P - 7) then
            Flags'Result = 0
          else
            (Flags'Result and Leaf) = Leaf
            and ((Flags'Result and User) /= 0) = (P in 2 | 8 .. 9)
            and ((Flags'Result and Readonly) /= 0) = (P <= 2 or P >= 10)
            and ((Flags'Result and PXN) = 0) = (P < 2)
            and ((Flags'Result and UXN) = 0) = (P = 2)
            and ((Flags'Result and Non_Global) /= 0) = (P in 2 | 8 .. 9));

   function Valid (Base, Mode : Word) return Boolean is
     (Mode <= 2 and Base < 2 ** 36 and Base mod Page_Size = 0
      and Base mod (2 ** 21) <= 2 ** 21 - 16 * Page_Size);
   function Descriptor (I : Slot; Base, Mode : Word) return Word
     with Pre => Valid (Base, Mode);

   procedure Build (T : out Tables; Base, Mode : Word)
     with Export, Convention => C, External_Name => "build_pages",
       Global => null, Relaxed_Initialization => T, Pre => Valid (Base, Mode),
       Post => T'Initialized and then (for all I in Slot => T (I) = Descriptor (I, Base, Mode));
end Pages;
