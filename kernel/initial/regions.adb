package body Regions with SPARK_Mode is
   Kernel_RX : constant Word := Pages.Leaf or Pages.Readonly or Pages.UXN;
   Kernel_RW : constant Word := Pages.Leaf or Pages.PXN or Pages.UXN;
   User_RX   : constant Word := Pages.Leaf or Pages.User or Pages.Non_Global
     or Pages.PXN or Pages.Readonly;
   User_RW   : constant Word := Kernel_RW or Pages.User or Pages.Non_Global;

   function Descriptor (I : Slot; Mask : Rights; Program : Image; J : Pages.Slot) return Word is
      VA : constant Word := 16#4000_0000# + Word (J mod 512) * Pages.Page_Size;
   begin
      --  VZ enters with the MMU off at PA 0x70080000. The shared
      --  supervisor-only L3 preserves W^X across every TTBR switch.
      if Apple then
         case J is
            when 896 => return 16#7008_7003#;
            when 897 .. 900 =>
               return (16#7000_0000# + Word (J - 896) * 2 ** 21) or (Kernel_RW - 2)
                 or (if J = 898 then Pages.Readonly else 0);
            when 513 .. 516 => return 0;
            when others => null;
         end case;
      end if;
      case J is
         when 1   => return Root (I) + 4096 + 3;
         when 512 => return Root (I) + 8192 + 3;
         when 513 | 515 | 516 =>
            return (16#4000_0000# + Word (J - 512) * 2 ** 21) or (Kernel_RW - 2);
         when 514 => return 16#4040_0000# or (Kernel_RW - 2) or Pages.Readonly;
         when 1024 .. 1535 =>
            case VA is
               when 16#4008_0000# .. 16#4008_7FFF# => return (Bias + VA) or Kernel_RX;
               when 16#4008_8000# .. 16#4009_FFFF# => return (Bias + VA) or Kernel_RW;
               when Code_Base .. Code_Base + 32767 => return (Text (Program) + VA - Code_Base) or User_RX;
               when 16#400F_0000# .. 16#400F_7FFF# =>
                  return (Bias + Data_Base + VA - 16#400F_0000#) or Kernel_RW or Pages.Readonly;
               when Controller => return (if Apple then 16#1000_0000# else 16#0800_0000#) or Kernel_RW or 4;
               when Serial .. Console_Last =>
                  if (Mask and Console) /= 0 then
                     if not Apple then return 16#0900_0000# or User_RW or 4; end if;
                     case VA - Serial is
                        when 0 => return 16#5000_0000# or User_RW or 4;
                        when 4096 => return 16#5000_1000# or User_RW or 4;
                        when 8192 => return 16#5000_4000# or User_RW or 4;
                        when 12288 => return 16#5000_8000# or User_RW or 4;
                        when others => return (Console_Window.Physical + VA - Console_Window.Pool) or User_RW;
                     end case;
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

   function Shared_Leaf (N : Page_Number; Writable : Boolean) return Word is
     ((Shared_Base + N * 4096) or User_RW or
        (if Writable then 0 else Pages.Readonly));

   procedure Endow (T : in out Pages.Tables) is
      Before : constant Pages.Tables := T with Ghost;
   begin
      for J in Word range 0 .. 15 loop
         T (Leaf_At (16#4011_0000#) + Natural (J)) :=
           (Bias + 16#4011_0000# + J * 4096) or User_RW;
         T (Leaf_At (16#4014_0000#) + Natural (J)) :=
           (Bias + 16#402C_0000# + J * 4096) or User_RW;
         pragma Loop_Invariant (for all K in Pages.Slot =>
           T (K) = Before (K) or (T (K) and Pages.Non_Global) /= 0);
      end loop;
      for J in Page_Number loop
         T (Leaf_At (16#4018_0000#) + Natural (J)) := Shared_Leaf (J, True);
         pragma Loop_Invariant (for all K in Pages.Slot =>
           T (K) = Before (K) or (T (K) and Pages.Non_Global) /= 0);
      end loop;
      T (Leaf_At (16#4015_0000#)) := (Bias + 16#402E_0000#) or User_RW;
   end Endow;

   function Resource_Entry (N : Resource) return Word is
     (Resource_Page (N) or User_RW or (if N >= 8 then 4 else 0));

   --  The trusted first actor gets configuration pages. No copy of these
   --  leaves is made by Prepare or by endowing the service constructor.
   procedure Board (T : in out Pages.Tables) is
      J : constant Pages.Slot := Board_Base;
   begin
      if Apple then
         --  Fixed Apple PCI configuration pages, visible to init only.
         for N in 0 .. 5 loop
            T (J + N) := ((if N = 5 then 16#4000_8000# else 16#4002_8000# + 32768 * Word (N))) or User_RW or 4;
         end loop;
         return;
      end if;
      T (J - 5) := 16#3F01_8000# or User_RW or 4;
      T (J - 4) := 16#1000_8000# or User_RW or 4;
      for N in 0 .. 2 loop
         T (J - 3 + N) := (16#4041_5000# + Word (N) * 4096) or User_RW;
      end loop;
      T (J) := 16#3F00_8000# or User_RW or 4;
      T (J + 1) := 16#0905_0000# or User_RW or 4;
      T (J + 2) := Resource_Entry (8);
      T (J + 3) := 16#3F01_0000# or User_RW or 4;
      T (J + 4) := 16#1000_4000# or User_RW or 4;
      for N in 5 .. 7 loop
         T (J + N) := (16#4041_0000# + Word (N - 5) * 4096) or User_RW;
      end loop;
      for N in 8 .. 13 loop
         T (J + N) := (16#4040_0000# + Word (N) * 4096) or User_RW;
      end loop;
   end Board;

   procedure Close_Board (T : in out Pages.Tables) is
   begin
      T (Setup) := (others => 0);
   end Close_Board;

   procedure Attach (T : in out Pages.Tables; Success : out Boolean) is
   begin
      Success := False;
      for N in Resource loop
         if T (Leaf (N)) /= 0 then return; end if;
         pragma Loop_Invariant (for all K in 0 .. N => T (Leaf (K)) = 0);
      end loop;
      for N in Resource loop
         T (Leaf (N)) := Resource_Entry (N);
         pragma Loop_Invariant
           (for all K in 0 .. N => T (Leaf (K)) = Resource_Entry (K));
      end loop;
      Success := True;
   end Attach;

   function Extra (Kind : Extension; J : Pages.Slot) return Word is
   begin
      if Kind = Large_Image then
         if J = 517 then return (Bias + 16#40A0_0000#) or (User_RX - 2); end if;
         if J = 518 then return (Bias + 16#40C0_0000#) or (User_RW - 2); end if;
      elsif Kind = Other_Image then
         if J = 519 then return (Bias + 16#40E0_0000#) or (User_RX - 2); end if;
         if J = 520 then return (Bias + 16#4100_0000#) or (User_RW - 2); end if;
      elsif Kind = Third_Image then
         if not Apple then return 0; end if;
         if J = 521 then return (Bias + 16#4120_0000#) or (User_RX - 2); end if;
         if J = 522 then return (Bias + 16#4140_0000#) or (User_RW - 2); end if;
      elsif Kind = Fifth_Device then
         if not Apple then return 0; end if;
         if J = Leaf (2) then return 16#7041_C000# or User_RW; end if;
         if J in Leaf_At (16#400C_8000#) .. Leaf_At (16#400C_A000#) then
            return (16#5500_0000# + (case J - Leaf_At (16#400C_8000#) is
              when 0 => 0, when 1 => 4096, when others => 16384)) or User_RW or 4;
         end if;
      elsif Kind = Fourth_Device and not Apple then return 0;
      elsif J in Leaf (0) .. Leaf (1) then
         return (Bias + (if Kind = Fourth_Device then 16#4041_A000# elsif Kind = Third_Device then 16#4041_8000# else 16#4041_3000#) + Word (J - Leaf (0)) * 4096) or User_RW;
      elsif J in Leaf (8) .. Leaf (11) then
         if Apple then
            return ((if Kind = Fourth_Device then 16#5400_0000# elsif Kind = Third_Device then 16#5200_0000# else 16#5100_0000#)
                    + (case J - Leaf (8) is when 0 => 0, when 1 => 4096,
                         when 2 => 32768, when others => 16384)) or User_RW or 4;
         end if;
         return ((if Kind = Third_Device then 16#1000_8000# else 16#1000_4000#) + Word (J - Leaf (8)) * 4096) or User_RW or 4;
      end if;
      return 0;
   end Extra;

   procedure Attach_Extra (T : in out Pages.Tables; Kind : Extension; Success : out Boolean) is
   begin
      Success := False;
      if not Apple and Kind in Fourth_Device | Fifth_Device | Third_Image then return; end if;
      for J in Pages.Slot loop
         if Extra (Kind, J) /= 0 and T (J) /= 0 then return; end if;
         pragma Loop_Invariant (for all K in 0 .. J => Extra (Kind, K) = 0 or T (K) = 0);
      end loop;
      for J in Pages.Slot loop
         if Extra (Kind, J) /= 0 then T (J) := Extra (Kind, J); end if;
         pragma Loop_Invariant (for all K in 0 .. J =>
           T (K) = (if Extra (Kind, K) = 0 then T'Loop_Entry (K) else Extra (Kind, K)));
      end loop;
      Success := True;
   end Attach_Extra;

   function Sealed (I : Slot; J : Word) return Word is
     ((Image_Base (I) + J * 4096) or User_RX);

   procedure Install (T : in out Pages.Tables; I : Slot) is
   begin
      for J in Word range 0 .. 7 loop
         T (Leaf_At (Code_Base) + Natural (J)) := Sealed (I, J);
         pragma Loop_Invariant
           (for all K in Word range 0 .. J =>
              T (Leaf_At (Code_Base) + Natural (K)) = Sealed (I, K));
      end loop;
   end Install;
end Regions;
