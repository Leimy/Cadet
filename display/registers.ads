package Registers with SPARK_Mode is
   type Word is mod 2 ** 64;
   -- Imported model of the external device and IPC state. Real accesses
   -- use the single-register assembly veneers in entrypoint.S.
   Hardware : Word with Import, Volatile, Async_Writers, Async_Readers, Effective_Writes;
   type U32 is mod 2 ** 32;
   type Call is record
      Pair, Ticket : Word;
   end record with Convention => C_Pass_By_Copy;

   subtype Bits8 is Word range 0 .. 2 ** 8 - 1;
   function Read8 (P : Word) return Bits8
     with Import, Convention => C, External_Name => "read8", Volatile_Function,
          Global => (Input => Hardware);
   subtype Bits16 is Word range 0 .. 2 ** 16 - 1;
   function Read16 (P : Word) return Bits16
     with Import, Convention => C, External_Name => "read16", Volatile_Function,
          Global => (Input => Hardware);
   subtype Bits32 is Word range 0 .. 2 ** 32 - 1;
   function Read32 (P : Word) return Bits32
     with Import, Convention => C, External_Name => "read32", Volatile_Function,
          Global => (Input => Hardware);
   procedure Write8 (P, V : Word)
     with Import, Convention => C, External_Name => "write8",
          Global => (In_Out => Hardware), Always_Terminates;
   procedure Write16 (P, V : Word)
     with Import, Convention => C, External_Name => "write16",
          Global => (In_Out => Hardware), Always_Terminates;
   procedure Write32 (P, V : Word)
     with Import, Convention => C, External_Name => "write32",
          Global => (In_Out => Hardware), Always_Terminates;
   procedure Fence with Import, Convention => C, External_Name => "fence_dma",
          Global => (In_Out => Hardware), Always_Terminates;
   function DMA_Base return Word
     with Import, Convention => C, External_Name => "dma_address", Global => null;
   procedure Fail with Import, Convention => C, External_Name => "device_failure", Global => null, No_Return;
   function Reply (Ticket : Word) return Call
     with Import, Convention => C, External_Name => "next_call", Volatile_Function,
          Global => (Input => Hardware);
end Registers;
