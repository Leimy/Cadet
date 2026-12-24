package body Reconciliation with SPARK_Mode is
   function Admit
     (Current, Seen, Mine, Total : Word; Present : Boolean) return Result is
     (if Seen < Current then Closed
      elsif Seen > Current then Ahead
      elsif Present then Proceed
      elsif Mine >= Per_Actor or Total >= Capacity then Receipt_Full
      else Registered);

   function Confirm
     (Current, Seen, Actual, Expected, Outstanding : Word;
      Owned, Done : Boolean) return Result is
     (if not Owned then Missing
      elsif Seen > Current or Actual not in Committed | Not_Committed | Mismatch
        then Unresolved
      elsif Expected /= Actual then Wrong_Outcome
      elsif Done then Duplicate_Ack
      elsif Outstanding = 0 then Failed
      elsif Seen < Current and Outstanding = 1 then Reclaimed
      else Acknowledged);
end Reconciliation;
