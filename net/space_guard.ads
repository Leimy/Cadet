--  A successful check authorizes one conditional append at the observed
--  head. The owner must still reject a changed head inside its transaction.
package Space_Guard with Pure, SPARK_Mode is
   type Word is mod 2 ** 64 with Size => 64;
   function Decide (Inherited, Present, Remove, Version, Base, Revision : Word)
                    return Word is
     (if Version > Base then 4
      elsif Inherited = 1 then
         (if Present = 0 then 1 elsif Version /= Revision then 2 else 0)
      elsif Present = 1 or Remove = 1 then 3
      elsif Revision > Base then 1
      else 0)
     with Global => null, Export, Convention => C, External_Name => "space_decide",
          Post => (if Decide'Result = 0 then
                     Revision <= Base and then
                     (if Inherited = 1 then Present /= 0 and Version = Revision
                      else Present /= 1 and Remove /= 1));

   --  The Station serializes one tuple's transitions inside change().
   --  The revision installed by a successful write is Cursor + 1.
   Ready : constant Word := 0;
   Held  : constant Word := 1;
   Done  : constant Word := 2;
   Take  : constant Word := 1;
   Move  : constant Word := 2;
   Finish : constant Word := 3;
   Last : constant Word := 2 ** 63 - 1;

   --  Exact retries only read the current receipt. A move names the
   --  previous holder and a different successor. A finish names just
   --  the current holder. No deadline or failure detector is trusted.
   function Ticket
     (State, Action, Revision, Seen, Cursor, Owner_Matches, Same_Target,
      Replay, Same_Result : Word) return Word is
     (if Replay = 1 then (if Same_Result = 1 then 1 else 4)
      elsif State = Done then 3
      elsif Seen = 0 or Revision /= Seen or Revision > Cursor then 2
      elsif Cursor >= Last then 4
      elsif State = Ready and Action = Take then 0
      elsif State = Held and Owner_Matches = 1 and
        ((Action = Move and Same_Target = 0) or
         (Action = Finish and Same_Target = 1)) then 0
      else 2)
     with Global => null, Export, Convention => C, External_Name => "ticket_decide",
       Post =>
         (if Ticket'Result = 0 then
            Replay /= 1 and State /= Done and Seen = Revision and Seen > 0
            and Cursor + 1 > Revision and Cursor + 1 <= Last and
            ((State = Ready and Action = Take) or
             (State = Held and Owner_Matches = 1 and
              ((Action = Move and Same_Target = 0) or
               (Action = Finish and Same_Target = 1)))))
         and (if Ticket'Result = 1 then Replay = 1 and Same_Result = 1);

   --  The immutable carrier manifest has one key per finished ticket.
   --  Its revision is the tracking number. Replay can read that number
   --  even when the Station can no longer allocate another revision.
   function Ship
     (State, Revision, Seen, Cursor, Same_Worker, Packed, Same_Order,
      Tracking, Same_Manifest : Word) return Word is
     (if State /= Done or Packed /= 1 then 5
      elsif Seen = 0 or Seen /= Revision or Revision > Cursor or
        Same_Worker /= 1 then 2
      elsif Same_Order /= 1 then 4
      elsif Tracking /= 0 then
        (if Tracking > Revision and Tracking <= Cursor and
           Same_Manifest = 1 then 1 else 4)
      elsif Cursor >= Last then 4
      else 0)
     with Global => null, Export, Convention => C, External_Name => "ship_decide",
       Post =>
         (if Ship'Result in 0 .. 1 then
            State = Done and Packed = 1 and Same_Worker = 1 and
            Same_Order = 1 and Seen = Revision and Seen > 0 and
            Revision <= Cursor)
         and (if Ship'Result = 0 then
                Tracking = 0 and Cursor + 1 > Revision and Cursor + 1 <= Last)
         and (if Ship'Result = 1 then
                Tracking > Revision and Tracking <= Cursor and Same_Manifest = 1);
end Space_Guard;
