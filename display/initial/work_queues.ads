with Pages; use Pages;
--  Drawing and networking each use four channels. A job stays in the queue of its last
--  executor. A single atomic word covers all eight entries so an
--  idle observation also excludes work in flight on another CPU.
package Work_Queues with Pure, SPARK_Mode is
   subtype Channel is Natural range 0 .. 7;
   subtype Local_Slot is Channel range 0 .. 3;
   subtype Mask is Word range 0 .. 255;
   Lower : constant Mask := 16#0F#;
   Upper : constant Mask := 16#F0#;
   function Bit (I : Channel) return Mask is (2 ** I);
   function Second_Group (I : Local_Slot) return Channel is (I + 4)
     with Post => Second_Group'Result > Local_Slot'Last
       and (Bit (Second_Group'Result) and Lower) = 0
       and (Bit (Second_Group'Result) and Upper) /= 0;
   function Ready (S : Word) return Mask is (S and 255);
   function Held (S : Word) return Mask is ((S / 256) and 255);
   function Live (S : Word) return Mask is ((S / 65536) and 255);
   function Available (S : Word) return Mask is (Ready (S) and not Held (S));
   function Quiet (S : Word) return Boolean is ((S and 65535) = 0);
   function Hint (S : Word) return Word is ((S / 2 ** 24) and 63);
   function Open (S : Word; Jobs : Mask) return Word is
     (((S + 2 ** 30) and not (2 ** 24 - 1)) or Jobs or Jobs * 65536)
     with Pre => Quiet (S),
          Post => Available (Open'Result) = Jobs and Held (Open'Result) = 0
            and Live (Open'Result) = Jobs;

   function Take (S : Word; I : Channel) return Word is
     ((S and not Bit (I)) or (Bit (I) * 256))
     with Pre => (Available (S) and Bit (I)) /= 0,
          Post => Held (Take'Result) = (Held (S) or Bit (I))
            and (Available (Take'Result) and Bit (I)) = 0
            and Live (Take'Result) = Live (S) and not Quiet (Take'Result);

   --  A turn may signal any linked peer. Request a fresh readiness
   --  check even for claimed channels. A racing failed probe releases
   --  its claim without erasing the newer request.
   function Finish (S : Word; I : Channel; Ran : Boolean; Next : Word) return Word is
     ((S and not (Bit (I) * 256 or 63 * 2 ** 24)) or Next * 2 ** 24 or
        (if Ran then Live (S) else 0))
     with Pre => Next in 1 .. 35 and (Held (S) and Bit (I)) /= 0,
          Post => Held (Finish'Result) = (Held (S) and not Bit (I))
            and Live (Finish'Result) = Live (S)
            and Ready (Finish'Result) = (Ready (S) or (if Ran then Live (S) else 0))
            and (if Quiet (Finish'Result) then Held (Finish'Result) = 0);
end Work_Queues;
