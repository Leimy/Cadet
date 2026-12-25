--  Revisions belong to a durable journal, independent of the event
--  cursor (compaction can change the journal without adding an event).
package Collection_Guard with Pure, SPARK_Mode is
   type Word is mod 2 ** 64 with Size => 64;
   function Advance (Op, Immutable, Current, Seen : Word) return Word is
     (if Current /= Seen or Current >= 2 ** 63 - 1 then 0
      elsif Current = 0 then
         (if (Op = 4 and Immutable = 0) or (Op = 7 and Immutable = 1) then 1 else 0)
      elsif Immutable = 0 and Op in 5 .. 6 then Current + 1
      else 0)
     with Export, Convention => C, External_Name => "collection_advance",
          Post => (if Advance'Result /= 0 then
                     Seen = Current and Advance'Result = Current + 1
                     and Advance'Result > Current and Advance'Result < 2 ** 63
                     and (if Immutable /= 0 then Current = 0 and Op = 7)
                     and (if Op in 5 .. 6 then Current > 0));
end Collection_Guard;
