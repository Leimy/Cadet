with Pages; use Pages;
--  EL0 policy shared by the two SQLite owners. Only a trusted accounting
--  operation can call this function. A second cutoff fails closed.
package Keeper_Policy with SPARK_Mode, Pure is
   function Reserve (Hz, Remaining : Word; Used : Boolean) return Word is
     (if Remaining = 0 and not Used and Hz in 1_000_000 .. 8_000_000_000
      then Hz / 4 else 0)
     with Post => (if Reserve'Result /= 0 then
         Remaining = 0 and not Used and Reserve'Result <= 2 ** 31 - 1
         and Reserve'Result * 4 <= Hz);
   --  Between approval and delivery no other command can replace a
   --  recipient. A grant must be the very next operation on this link.
   function Delivery (Pending, Recipient, Allowance, Slot, Amount : Word) return Boolean is
     (Pending /= 0 and Recipient in 0 .. 7 and Slot = Recipient and
      Amount = Allowance and Amount in 1 .. 2 ** 31 - 1)
     with Post => (if Delivery'Result then Pending /= 0 and Slot = Recipient
                   and Amount = Allowance and Amount > 0);
end Keeper_Policy;
