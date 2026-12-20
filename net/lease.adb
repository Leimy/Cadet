package body Lease with SPARK_Mode is
   function Bind (State, Device, Pool, IRQ, Seen : Word) return Word is
     (if State /= 0 or Device /= 1 or Pool /= 2 or IRQ /= 3 or Seen /= 1
      then 0 else 1);
   function Present (State, IRQ, Seen : Word) return Word is
     (if State /= 1 or IRQ /= 3 or Seen /= 1 then 0 else 1);

   function Release (State, Device, Seen : Word) return Word is
     (if State /= 1 or Device /= 1 or Seen /= 1 then 0 else 1);

   function Loan (Op, Actor, Busy, Epoch, Seen, Page_Id, Bytes : Word) return Word is
   begin
      if Epoch = 0 or Epoch >= Limit or Seen /= Epoch or Page_Id >= 4
        or Bytes > 1514
      then
         return 0;
      elsif Op = 1 and Actor = 0 and Busy = 0 then
         return 1;
      elsif Op = 2 and Actor = 1 and Busy = 1 then
         return 1;
      end if;
      return 0;
   end Loan;

   procedure Build (T : out Tables; Board : Word) is
   begin
      for I in Slot loop
         T (I) := Entry_At (I, Board);
         pragma Loop_Invariant
           (for all J in Slot'First .. I =>
               T (J)'Initialized and then T (J) = Entry_At (J, Board));
      end loop;
   end Build;
end Lease;
