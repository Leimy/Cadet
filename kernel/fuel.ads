with Keel; use Keel;
with Credit;
package Fuel is
   function Deposit (Amount, Epoch : Word) return Word
     with Export, Convention => C, External_Name => "deposit";
   function Debit (Elapsed : Word) return Word
     with Export, Convention => C, External_Name => "debit";
   function Refund return Word
     with Export, Convention => C, External_Name => "refund";
   function Finish return Word
     with Export, Convention => C, External_Name => "finish_grant";
   -- The live guest gives each independent execution context its own book.
   subtype Slot is Word range 0 .. 10;
   function Open_Grant (Index : Slot; Amount, Epoch : Word) return Word
     with Export, Convention => C, External_Name => "open_grant";
   function Debit_Slice (Index : Slot; Elapsed : Word) return Word
     with Export, Convention => C, External_Name => "debit_slice";
   function Close_Grant (Index : Slot; Elapsed : Word) return Word
     with Export, Convention => C, External_Name => "close_grant";
private
   Books : array (Slot) of Credit.Book :=
     (others => ((others => 0), 1, False, False))
     with Linker_Section => ".data.grants";
end Fuel;
