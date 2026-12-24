with Pages; use Pages;
with Lease;
with Start;
with Services; use Services;
with Desktop_Ports; use Desktop_Ports;
--  Trusted EL0 board owner. Only init maps the PCI configuration page,
--  the SMMU registers and its private translation tables.
procedure Network_Start (Role, Hz, CPUs, Grant, Period : Word) with SPARK_Mode is
   PCI  : constant Word := 16#4017_0000#;
   MMU  : constant Word := PCI + 4096;
   MMIO : constant Word := PCI + 8192;
   Tables : Pages.Tables with Import, External_Name => "dma_tables";
   function Read_Byte (A : Word) return Word with Import, Convention => C,
     External_Name => "read_byte", Volatile_Function, Global => (Input => Environment);
   function Read_Word (A : Word) return Word with Import, Convention => C,
     External_Name => "read_word", Volatile_Function, Global => (Input => Environment);
   procedure Half (A, V : Word) with Import, Convention => C,
     External_Name => "write_half", Global => (In_Out => Environment), Always_Terminates;
   procedure Write (A, V : Word) with Import, Convention => C,
     External_Name => "write_word", Global => (In_Out => Environment), Always_Terminates;
   procedure Double (A, V : Word) with Import, Convention => C,
     External_Name => "write_double", Global => (In_Out => Environment), Always_Terminates;
   procedure Barrier with Import, Convention => C, External_Name => "barrier",
     Global => (In_Out => Environment), Always_Terminates;

   Other : constant Word := PCI + 16#3000#;
   Third_Config : constant Word := PCI - 5 * 4096;
   Third_Tables : Pages.Tables with Import, External_Name => "third_tables";
   Disk_Tables : Pages.Tables with Import, External_Name => "disk_tables";
   procedure Endpoint (Config, Window, Base : Word) is
      P, Kind, Flags, Page, V : Word;
   begin
      Half (Config + 4, 0);
      P := Read_Byte (Config + 16#34#);
      Flags := 0;
      for I in 1 .. 32 loop
         exit when P = 0;
         Require (P in 64 .. 252 and P mod 4 = 0);
         V := Read_Byte (Config + P);
         if V = 9 then
            Kind := Read_Byte (Config + P + 3);
            if Kind in 1 .. 4 then
               Page := (case Kind is when 1 => 0, when 2 => 3, when 3 => 1, when others => 2);
               V := Read_Byte (Config + P + 4);
               Require (V = 4);
               V := Read_Word (Config + P + 8);
               Require (V = 4096 * Page);
               if Kind = 2 then
                  V := Read_Word (Config + P + 16);
                  Require (V = 4);
               end if;
               Flags := Flags or 2 ** Natural (Kind);
            end if;
         end if;
         P := Read_Byte (Config + P + 1);
      end loop;
      Require (Flags = 30);
      Write (Config + 32, Base);
      Write (Config + 36, 0);
      Half (Config + 4, 2);
      Write (Window, 1);
      V := Read_Word (Window + 4);
      Require ((V and 2) /= 0); -- ACCESS_PLATFORM
      Write (Window, 0);
   end Endpoint;

   procedure Configure is
      Stream : constant Word := PCI + 16#B000#;
      Device : constant Word := Stream + 8 * 64;
      Second : constant Word := Stream + 16 * 64;
      V : Word;
      Third : constant Word := Stream + 24 * 64;
      Block, Extra : Boolean;
   begin
      V := Read_Word (PCI);
      Require (V = 16#1041_1AF4#);
      Endpoint (PCI, MMIO, 16#1000_0000#);
      V := Read_Word (Other);
      Block := V = 16#1042_1AF4#;
      if Block then Endpoint (Other, PCI + 16#4000#, 16#1000_4000#); end if;
      V := Read_Word (Third_Config);
      Extra := V = 16#1042_1AF4#;
      if Extra then Endpoint (Third_Config, Third_Config + 4096, 16#1000_8000#); end if;
      V := Read_Word (MMU);
      Require ((V and 1) /= 0);
      V := Read_Word (MMU + 16#24#);
      Require (V = 0);

      --  Stage 2 permits only eight pages at IOVA 0x200000 for RID 8.
      Lease.Build (Tables, 1);
      Require (Tables (513) = 16#4040_A003#);
      for I in 0 .. 7 loop
         Require (Tables (1024 + I) = 16#4040_07FF# + Word (I) * 4096);
      end loop;
      for I in Word range 0 .. 1535 loop Store (Stream + I * 8, 0); end loop;
      Store (Device + 16, 1 + 16#23559# * 2 ** 32 + 2 ** 51 + 2 ** 58);
      Store (Device + 24, 16#4040_8000#);
      Store (Device, 13);
      if Block then
         Lease.Build (Disk_Tables, 2);
         Require (Disk_Tables (1026) = 0);
         Store (Second + 16, 2 + 16#23559# * 2 ** 32 + 2 ** 51 + 2 ** 58);
         Store (Second + 24, 16#4041_0000#);
         Store (Second, 13);
      end if;
      if Extra then
         Lease.Build (Third_Tables, 3);
         Require (Third_Tables (1026) = 0);
         Store (Third + 16, 3 + 16#23559# * 2 ** 32 + 2 ** 51 + 2 ** 58);
         Store (Third + 24, 16#4041_5000#);
         Store (Third, 13);
      end if;
      Barrier;
      Write (MMU + 16#44#, 2 ** 31 + 2 ** 20);
      Double (MMU + 16#80#, 16#4040_B000#);
      Write (MMU + 16#88#, 6);
      Double (MMU + 16#A0#, 16#4040_C005#);
      Double (MMU + 16#90#, 16#4040_D005#);
      Write (MMU + 16#20#, 13);
      Barrier;
      V := Read_Word (MMU + 16#24#);
      Require (V = 13);
      if Block then Half (Other + 4, 16#406#); end if; -- polled completion, INTx disabled
      if Extra then Half (Third_Config + 4, 16#406#); end if;
      Half (PCI + 4, 6); -- enable bus mastering only after translation
      Barrier;
   end Configure;
begin
   if Role = 0 then
      Configure;
      Require (Tables (0) = 16#4040_9003#);
   end if;
   Start (Role, Hz, CPUs, Grant, Period);
end Network_Start;
