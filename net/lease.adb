package body Lease with SPARK_Mode is
   function Bind (State, Device, Pool, IRQ, Seen : Word) return Word is
     (if State /= 0 or Device /= 1 or Pool /= 2 or IRQ /= 3 or Seen /= 1
      then 0 else 1);
   function Present (State, IRQ, Seen : Word) return Word is
     (if State /= 1 or IRQ /= 3 or Seen /= 1 then 0 else 1);

   function Release (State, Device, Seen : Word) return Word is
     (if State /= 1 or Device /= 1 or Seen /= 1 then 0 else 1);

   procedure Build (T : out Tables) is
   begin
      for I in Slot loop
         T (I) := Entry_At (I);
         pragma Loop_Invariant
           (for all J in Slot'First .. I =>
               T (J)'Initialized and then T (J) = Entry_At (J));
      end loop;
   end Build;
end Lease;
