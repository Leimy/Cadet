with Grants; use Grants;
with Pages;
with Platform;
with Console_Window;
package Regions with Pure, SPARK_Mode is
   use type Word;
   use type Pages.Tables;
   --  Native actor windows from kernel/layout.h. The immutable image is
   --  loaded once. The ELF's data segment is an EL1-only template.
   --  Actor addresses stay fixed. Only physical backing moves.
   Apple : constant Boolean := Platform.Apple;
   Bias : constant Word := (if Apple then 16#3000_0000# else 0);
   Console_Last : constant Word := (if Apple then Console_Window.Limit - 1 else 16#400D_0FFF#);
   Code_Base  : constant Word := 16#400A_1000#;
   Serial     : constant Word := Console_Window.Base;
   Data_Base  : constant Word := 16#4010_0000#;
   Stack_Base : constant Word := 16#4012_0000#;
   Stack_Top  : constant Word := Stack_Base + 16#4000#;
   Roots      : constant Word := Bias + 16#4060_0000#;
   function Root (I : Slot) return Word is (Roots + I * 16#3000#);
   Extent : constant Word := 16#C000#;
   Count : constant Word := Slot'Last + 1;
   Extra_Base : constant Word := Roots + Count * 16#3000#;
   Images_Base : constant Word := Extra_Base + (Count - 8) * Extent;
   pragma Compile_Time_Error
     (Images_Base + Count * 32768 > Bias + 16#40A0_0000#, "context pool exceeds kernel mapping");
   function Private_Base (I : Slot) return Word is
     (if I < 8 then Bias + 16#4022_0000# + I * Extent
      else Extra_Base + (I - 8) * Extent);
   function Backing (I : Slot) return Word is (Private_Base (I))
     with Post =>
       (for all J in Slot =>
          (if J /= I then Backing'Result + Extent <= Private_Base (J)
           or else Private_Base (J) + Extent <= Backing'Result));

   --  Slot zero is the original boot ELF. Two optional ELF images have
   --  identical virtual windows and their own physical RX and RW templates.
   subtype Image is Word range 0 .. 2;
   function Text (Program : Image) return Word is
     (if Program = 0 then Bias + Code_Base else Bias + 16#4040_0000# + (Program - 1) * 65536);
   function Template (Program : Image) return Word is
     (if Program = 0 then 16#400F_0000# else Text (Program) + 32768);

   function Leaf_At (VA : Word) return Pages.Slot is
     (1024 + Natural (VA / Pages.Page_Size mod 512));

   --  VZ boot grant 11 reserves a single 2 MiB normal-memory block.
   --  VA 0x42000000, above the ELF windows and outside every L3 alias.
   Block_Index : constant Pages.Slot := 528;
   Block_RW : constant Word := (Bias + 16#4200_0000#) or (Pages.Leaf - 2)
     or Pages.User or Pages.Non_Global or Pages.PXN or Pages.UXN;

   Block_RO : constant Word := Block_RW or Pages.Readonly;
   pragma Compile_Time_Error
     ((Block_RW and Pages.Readonly) /= 0 or (Block_RO and Pages.Non_Global) = 0,
      "block permission or ASID tag mismatch");

   --  Exactly these L3 leaves are visible to the current actor. A caller
   --  cannot transfer access to its saved registers or private memory.
   function Descriptor (I : Slot; Mask : Rights; Program : Image; J : Pages.Slot) return Word
     with Post =>
       (if J = Block_Index then Descriptor'Result = 0) and then
       (if (Descriptor'Result and Pages.User) /= 0 then
          (Descriptor'Result and Pages.Non_Global) /= 0) and then
       (((Descriptor'Result and Pages.User) /= 0) =
         (J in Leaf_At (Code_Base) .. Leaf_At (Code_Base) + 7
            | Leaf_At (Data_Base) .. Leaf_At (Data_Base) + 7
            | Leaf_At (Stack_Base) .. Leaf_At (Stack_Base) + 3
          or (J in Leaf_At (Serial) .. Leaf_At (Console_Last) and (Mask and Console) /= 0)))
       and then
         (if J in Leaf_At (Code_Base) .. Leaf_At (Code_Base) + 7 then
             (Descriptor'Result and 16#FFFF_F000#) =
               Text (Program) + Word (J - Leaf_At (Code_Base)) * 4096
             and (Descriptor'Result and Pages.Readonly) /= 0
          elsif J in Leaf_At (Data_Base) .. Leaf_At (Data_Base) + 7 then
             (Descriptor'Result and 16#FFFF_F000#) =
               Backing (I) + Word (J - Leaf_At (Data_Base)) * 4096
          elsif Apple and then (Mask and Console) /= 0 and then
            J in Leaf_At (Console_Window.Pool) .. Leaf_At (Console_Last) then
             (Descriptor'Result and 16#FFFF_F000#) =
               Console_Window.Physical + Word (J - Leaf_At (Console_Window.Pool)) * 4096
             and (Descriptor'Result and (Pages.PXN or Pages.UXN)) = (Pages.PXN or Pages.UXN)
          elsif J in Leaf_At (Stack_Base) .. Leaf_At (Stack_Base) + 3 then
             (Descriptor'Result and 16#FFFF_F000#) =
               Backing (I) + 32768 + Word (J - Leaf_At (Stack_Base)) * 4096);
   procedure Build (T : out Pages.Tables; I : Slot; Mask : Rights; Program : Image)
     with Global => null, Relaxed_Initialization => T,
       Post => T'Initialized and then
         (for all J in Pages.Slot => T (J) = Descriptor (I, Mask, Program, J));
   --  The machine endowment is a fixed pool of transferable data pages
   --  and private staging windows. EL0 selects links and image contents.
   --  Keep the shared pool above the staging and startup areas and
   --  below the first privileged trap stack.
   subtype Page_Number is Word range 0 .. (if Apple then 25 else 21);
   Shared_Base : constant Word := Bias + 16#402E_1000#;
   pragma Compile_Time_Error
     (Shared_Base + (Page_Number'Last + 1) * 4096 > Bias + 16#4030_0000#,
      "shared pages overlap privileged stacks");
   procedure Endow (T : in out Pages.Tables)
     with Post => (for all J in Pages.Slot => T (J) = T'Old (J) or
                      (T (J) and Pages.Non_Global) /= 0);

   --  Optional board resource. The first actor sets up translation.
   --  Only the endpoint window is transferable, once per boot.
   Controller : constant Word := 16#400E_0000#;
   Pool : constant Word := 16#400B_4000#;
   Registers : constant Word := 16#400C_0000#;
   subtype Resource is Natural range 0 .. 11;
   function Leaf (N : Resource) return Pages.Slot is
     (if N < 8 then Leaf_At (Pool) + N else Leaf_At (Registers) + N - 8);
   function Resource_Page (N : Resource) return Word is
     (if N < 8 then Bias + 16#4040_0000# + 4096 * Word (N)
      elsif Apple then 16#5300_0000# + (case N is
          when 8 => 0, when 9 => 4096, when 10 => 32768, when others => 16384)
      else 16#1000_0000# + 4096 * Word (N - 8));
   function Resource_Entry (N : Resource) return Word
     with Post =>
       (Resource_Entry'Result and 16#FFFF_F000#) = Resource_Page (N)
       and (Resource_Entry'Result and (Pages.User or Pages.Non_Global)) = (Pages.User or Pages.Non_Global)
       and (Resource_Entry'Result and Pages.UXN) /= 0
       and (Resource_Entry'Result and Pages.PXN) /= 0
       and ((Resource_Entry'Result and 4) /= 0) = (N >= 8);
   Board_Base : constant Pages.Slot := 1024 + 16#170#; -- VA 0x40170000
   subtype Setup is Pages.Slot range Board_Base - 5 .. Board_Base + 13;
   --  Independent, boot-pinned image and polled device windows.
   type Extension is (Large_Image, Second_Device, Other_Image, Third_Device,
                      Fourth_Device, Fifth_Device, Third_Image);
   function Executable (Kind : Extension; J : Pages.Slot) return Boolean is
     ((Kind = Large_Image and J = 517) or (Kind = Other_Image and J = 519)
      or (Apple and Kind = Third_Image and J = 521));
   function Extra (Kind : Extension; J : Pages.Slot) return Word
     with Post => (if J = Block_Index then Extra'Result = 0) and then
       (if Kind = Third_Image then
          (Extra'Result /= 0) = (Apple and J in 521 .. 522)) and then
       (if Extra'Result /= 0 then
        (Extra'Result and (Pages.User or Pages.PXN or Pages.Non_Global)) = (Pages.User or Pages.PXN or Pages.Non_Global)
        and ((Extra'Result and Pages.UXN) = 0) = Executable (Kind, J)
        and ((Extra'Result and Pages.Readonly) /= 0) = Executable (Kind, J));
   procedure Attach_Extra (T : in out Pages.Tables; Kind : Extension; Success : out Boolean)
     with Post => (for all J in Pages.Slot =>
       (if Success and then Extra (Kind, J) /= 0 then
          T'Old (J) = 0 and T (J) = Extra (Kind, J)
        else T (J) = T'Old (J)));
   procedure Board (T : in out Pages.Tables)
     with Post => (for all J in Pages.Slot => T (J) = T'Old (J) or
                      (T (J) and Pages.Non_Global) /= 0);
   procedure Close_Board (T : in out Pages.Tables)
     with Post =>
       (for all J in Pages.Slot => T (J) = (if J in Setup then 0 else T'Old (J)));
   procedure Attach (T : in out Pages.Tables; Success : out Boolean)
     with Post => (if Success then
       (for all N in Resource =>
         T'Old (Leaf (N)) = 0 and T (Leaf (N)) = Resource_Entry (N))
       else T = T'Old);
   function Image_Base (I : Slot) return Word is (Images_Base + I * 32768);
   function Shared_Leaf (N : Page_Number; Writable : Boolean) return Word
     with Post =>
       (Shared_Leaf'Result and 16#FFFF_F000#) = Shared_Base + N * 4096
       and (Shared_Leaf'Result and (Pages.User or Pages.Non_Global)) = (Pages.User or Pages.Non_Global)
       and ((Shared_Leaf'Result and Pages.Readonly) = 0) = Writable
       and (Shared_Leaf'Result and Pages.UXN) /= 0
       and (Shared_Leaf'Result and Pages.PXN) /= 0;
   function Sealed (I : Slot; J : Word) return Word with Pre => J < 8,
     Post => (Sealed'Result and 16#FFFF_F000#) = Image_Base (I) + J * 4096
       and (Sealed'Result and (Pages.User or Pages.Non_Global)) = (Pages.User or Pages.Non_Global)
       and (Sealed'Result and Pages.Readonly) /= 0
       and (Sealed'Result and Pages.UXN) = 0
       and (Sealed'Result and Pages.PXN) /= 0;
   procedure Install (T : in out Pages.Tables; I : Slot)
     with Post =>
       (for all J in Word range 0 .. 7 =>
          T (Leaf_At (Code_Base) + Natural (J)) = Sealed (I, J));
end Regions;
