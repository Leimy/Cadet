with Pages; use Pages;
package Lease with SPARK_Mode, Pure is
   -- One boot grant for the one pinned EL0 driver. Zero = not yet bound,
   -- one = live, two = retired. No reuse until a device reset at cold boot.
   function Bind (State, Device, Pool, IRQ, Seen : Word) return Word
     with Global => null, Export, Convention => C, External_Name => "bind_grant",
          Post => Bind'Result =
            (if State = 0 and Device = 1 and Pool = 2 and IRQ = 3 and Seen = 1
             then 1 else 0);

   function Present (State, IRQ, Seen : Word) return Word
     with Global => null, Export, Convention => C, External_Name => "irq_grant",
          Post => Present'Result = (if State = 1 and IRQ = 3 and Seen = 1 then 1 else 0);

   function Release (State, Device, Seen : Word) return Word
     with Global => null, Export, Convention => C, External_Name => "release_grant",
          Post => Release'Result =
            (if State = 1 and Device = 1 and Seen = 1 then 1 else 0);

   -- Loan 1 = offer, 2 = return. Page is relative to the packet subset,
   -- never a caller-supplied address. Reserve the top epoch for exhaustion.
   Limit : constant Word := 2 ** 48 - 1;
   function Loan (Op, Actor, Busy, Epoch, Seen, Page_Id, Bytes : Word) return Word
     with Global => null, Export, Convention => C, External_Name => "allow_loan",
          Post => Loan'Result =
            (if Page_Id < 4 and Bytes <= 1514 and Seen = Epoch
                 and Epoch in 1 .. Limit - 1
                 and ((Op = 1 and Actor = 0 and Busy = 0)
                      or (Op = 2 and Actor = 1 and Busy = 1))
             then 1 else 0);

   Pool_Base : constant Word := 16#4009_A000#;
   Pool_Pages : constant Word := 8;
   -- Stage 2, 4 KiB leaf, normal WB, inner shareable, AF, read/write.
   Attr : constant Word := 16#7FF#;
   function Leaf_At (Index : Word) return Word is
     (if Index < Pool_Pages then Pool_Base + Index * Page_Size + Attr else 0)
     with Export, Convention => C, External_Name => "dma_leaf",
       Post =>
       (if Index < Pool_Pages then
          Leaf_At'Result / Page_Size = Pool_Base / Page_Size + Index
          and Leaf_At'Result mod Page_Size = Attr
        else Leaf_At'Result = 0);

   -- The full L1/L2/L3 translation tree, including every invalid entry.
   -- Board 0 is the original loan test. Board 1 is the SMP guest.
   -- Boards 2 and 3 each have their own root and two private pages.
   Stack_Pool : constant Word := 16#4040_0000#;
   function Entry_At (I : Slot; Board : Word) return Word is
     (case I is
        when 0 => (if Board = 0 then 16#4008_D003# elsif Board = 3 then 16#4041_6003# elsif Board = 2 then 16#4041_1003# else 16#4040_9003#),
        when Entries + 1 => (if Board = 0 then 16#4008_E003# elsif Board = 3 then 16#4041_7003# elsif Board = 2 then 16#4041_2003# else 16#4040_A003#),
        when 2 * Entries .. 2 * Entries + 7 =>
           (if Board >= 2 and I >= 2 * Entries + 2 then 0 else
             (if Board = 0 then Pool_Base elsif Board = 3 then 16#4041_8000# elsif Board = 2 then 16#4041_3000# else Stack_Pool)
             + Word (I - 2 * Entries) * Page_Size + Attr),
        when others => 0);

   procedure Build (T : out Tables; Board : Word)
     with Global => null, Export, Convention => C, External_Name => "build_dma",
          Pre => Board <= 3,
          Relaxed_Initialization => T,
          Post => T'Initialized and then
            (for all I in Slot => T (I) = Entry_At (I, Board));
end Lease;
