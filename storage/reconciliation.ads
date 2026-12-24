--  The issuer supplies the authenticated namespace. Counts include
--  acknowledged entries still needed until a generation can be closed.
with Grants; use Grants;
package Reconciliation with SPARK_Mode, Pure is
   Per_Actor : constant := 32;
   Capacity  : constant := 256;

   type Action is (Submit, Track, Acknowledge, Inspect, Forget, Summary);
   type Result is (Proceed, Registered, Receipt_Full, Ahead, Closed,
                   Acknowledged, Reclaimed, Duplicate_Ack, Missing,
                   Wrong_Outcome, Unresolved, Waiting, Failed, Counts, Legacy_Counts);

   function Admit
     (Current, Seen, Mine, Total : Word; Present : Boolean) return Result
     with Global => null,
       Post =>
         (if Admit'Result = Registered then
             Current = Seen and not Present and Mine < Per_Actor and Total < Capacity
             and Mine + 1 <= Per_Actor and Total + 1 <= Capacity)
         and (if Current = Seen and Present then Admit'Result = Proceed)
         and (if Current /= Seen then Admit'Result in Ahead | Closed)
         and (if Admit'Result = Proceed then Current = Seen and Present);

   function Confirm
     (Current, Seen, Actual, Expected, Outstanding : Word;
      Owned, Done : Boolean) return Result
     with Global => null,
       Post =>
         (if Confirm'Result in Acknowledged | Reclaimed then
            Owned and not Done and Outstanding > 0 and Seen <= Current
            and Actual = Expected and Actual in Committed | Not_Committed | Mismatch)
         and (if Confirm'Result = Reclaimed then
                Seen < Current and Outstanding = 1)
         and (if not Owned then Confirm'Result = Missing)
         and (if Actual in Unknown | Still_Open | Future then
                 Confirm'Result not in Acknowledged | Reclaimed);
end Reconciliation;
