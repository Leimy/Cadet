with Virtblk;
package body Local_Block with SPARK_Mode is
   Q : Virtblk.Queue := (False, False, True, 0, 0);
   function Transfer (Op, Sector, Count : Word) return Word is
      Success : Boolean;
   begin
      if not Q.Ready then Virtblk.Start (Q, Local => True); end if;
      Virtblk.Transfer (Q, Op, Sector, Count, Success);
      return (if Success then 1 else 0);
   end Transfer;
end Local_Block;
