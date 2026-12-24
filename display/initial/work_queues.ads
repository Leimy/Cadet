with Pages; use Pages;
--  The desktop has four channels. A job stays in the queue of its last
--  executor. A single atomic word covers the four queue entries so an
--  idle observation also excludes work in flight on another CPU.
package Work_Queues with Pure, SPARK_Mode is
   subtype Channel is Natural range 0 .. 3;
   subtype Mask is Word range 0 .. 15;
   function Bit (I : Channel) return Mask is (2 ** I);
   function Ready (S : Word) return Mask is (S and 15);
   function Held (S : Word) return Mask is ((S / 16) and 15);
   function Live (S : Word) return Mask is ((S / 256) and 15);
   function Available (S : Word) return Mask is (Ready (S) and not Held (S));
   function Quiet (S : Word) return Boolean is ((S and 255) = 0);
   function Hint (S : Word) return Word is ((S / 4096) and 63);
   function Open (S : Word; Jobs : Mask) return Word is
     (((S + 2 ** 18) and not 4095) or Jobs or Jobs * 256)
     with Pre => Quiet (S),
          Post => Available (Open'Result) = Jobs and Held (Open'Result) = 0;

   function Take (S : Word; I : Channel) return Word is
     ((S and not Bit (I)) or (Bit (I) * 16))
     with Pre => (Available (S) and Bit (I)) /= 0,
          Post => Held (Take'Result) = (Held (S) or Bit (I))
            and (Available (Take'Result) and Bit (I)) = 0
            and not Quiet (Take'Result);

   --  A turn may signal any linked peer. Request a fresh readiness
   --  check even for claimed channels. A racing failed probe releases
   --  its claim without erasing the newer request.
   function Finish (S : Word; I : Channel; Ran : Boolean; Next : Word) return Word is
     ((S and not (Bit (I) * 16 or 63 * 4096)) or Next * 4096 or
        (if Ran then Live (S) else 0))
     with Pre => Next in 1 .. 35 and (Held (S) and Bit (I)) /= 0,
          Post => Held (Finish'Result) = (Held (S) and not Bit (I))
            and Ready (Finish'Result) = (Ready (S) or (if Ran then Live (S) else 0))
            and (if Quiet (Finish'Result) then Held (Finish'Result) = 0);
end Work_Queues;
