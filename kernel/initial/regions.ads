with Grants; use Grants;
with Pages;
package Regions with Pure, SPARK_Mode is
   use type Word;
   --  Native actor windows from kernel/layout.h. The immutable image is
   --  loaded once. The ELF's data segment is an EL1-only template.
   Code_Base  : constant Word := 16#400A_1000#;
   Serial     : constant Word := 16#400D_0000#;
   Data_Base  : constant Word := 16#4010_0000#;
   Stack_Base : constant Word := 16#4012_0000#;
   Stack_Top  : constant Word := Stack_Base + 16#4000#;
   Roots      : constant Word := 16#4020_0000#;
   function Root (I : Slot) return Word is (Roots + I * 16#3000#);
   function Backing (I : Slot) return Word is (16#4022_0000# + I * 16#C000#);

   function Leaf_At (VA : Word) return Pages.Slot is
     (1024 + Natural (VA / Pages.Page_Size mod 512));

   --  Exactly these L3 leaves are visible to the current actor. A caller
   --  cannot transfer access to its saved registers or private memory.
   function Descriptor (I : Slot; Mask : Rights; J : Pages.Slot) return Word
     with Post =>
       ((Descriptor'Result and Pages.User) /= 0) =
         (J in Leaf_At (Code_Base) .. Leaf_At (Code_Base) + 7
            | Leaf_At (Data_Base) .. Leaf_At (Data_Base) + 7
            | Leaf_At (Stack_Base) .. Leaf_At (Stack_Base) + 3
          or (J = Leaf_At (Serial) and (Mask and Console) /= 0));
   procedure Build (T : out Pages.Tables; I : Slot; Mask : Rights)
     with Global => null, Relaxed_Initialization => T,
       Post => T'Initialized and then
         (for all J in Pages.Slot => T (J) = Descriptor (I, Mask, J));
end Regions;
