package body Regions with SPARK_Mode is
   Kernel_RX : constant Word := Pages.Leaf or Pages.Readonly or Pages.UXN;
   Kernel_RW : constant Word := Pages.Leaf or Pages.PXN or Pages.UXN;
   User_RX   : constant Word := Pages.Leaf or Pages.User or Pages.Non_Global
     or Pages.PXN or Pages.Readonly;
   User_RW   : constant Word := Kernel_RW or Pages.User or Pages.Non_Global;

   function Descriptor (I : Slot; Mask : Rights; Program : Image; J : Pages.Slot) return Word is
      VA : constant Word := 16#4000_0000# + Word (J mod 512) * Pages.Page_Size;
   begin
      case J is
         when 1   => return Root (I) + 4096 + 3;
         when 512 => return Root (I) + 8192 + 3;
         when 513 => return Roots or (Kernel_RW - 2); -- privileged 2 MiB block
         when 514 => return 16#4040_0000# or (Kernel_RW - 2) or Pages.Readonly;
         when 1024 .. 1535 =>
            case VA is
               when 16#4008_0000# .. 16#4008_7FFF# => return VA or Kernel_RX;
               when 16#4008_8000# .. 16#4009_FFFF# => return VA or Kernel_RW;
               when Code_Base .. Code_Base + 32767 => return (Text (Program) + VA - Code_Base) or User_RX;
               when 16#400C_0000# .. 16#400C_7FFF# =>
                  return (Data_Base + VA - 16#400C_0000#) or Kernel_RW or Pages.Readonly;
               when Serial =>
                  if (Mask and Console) /= 0 then
                     return 16#0900_0000# or User_RW or 4; -- device memory
                  end if;
               when Data_Base .. Data_Base + 32767 =>
                  return (Backing (I) + VA - Data_Base) or User_RW;
               when Stack_Base .. Stack_Top - 1 =>
                  return (Backing (I) + 32768 + VA - Stack_Base) or User_RW;
               when others => null;
            end case;
         when others => null;
      end case;
      return 0;
   end Descriptor;

   procedure Build (T : out Pages.Tables; I : Slot; Mask : Rights; Program : Image) is
   begin
      for J in Pages.Slot loop
         T (J) := Descriptor (I, Mask, Program, J);
         pragma Loop_Invariant
           (for all K in Pages.Slot'First .. J =>
              T (K)'Initialized and then T (K) = Descriptor (I, Mask, Program, K));
      end loop;
   end Build;
end Regions;
