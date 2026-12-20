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
private
   Money : Credit.Book := ((others => 0), 1, False, False)
     with Linker_Section => ".data.port";
end Fuel;
