with Keel;
with Receipt; use Receipt;

-- Each CPU owns one lane. The port grants exclusive access to the
-- server frame separately, before calling Bind and until Finish.
package Passive with SPARK_Mode is
   subtype Word is Keel.Word;
   use type Keel.Word;
   type Phase is (Idle, Waiting, Running);
   type Lane is record
      Money : Account;
      Id, Hz, Grant, Posted, Frozen, Waited, Wins : Word;
      State : Phase;
   end record with Convention => C;
   pragma Compile_Time_Error (Lane'Size > 128 * 8, "lane exceeds port allocation");
   type Report is array (0 .. 7) of Word with Component_Size => 64;
   function Valid_Lane (L : Lane) return Boolean is
     (Valid (L.Money) and L.Id <= 1 and L.Grant in 1 .. 2 ** 31 - 1
      and L.Money.Key < 2 ** 60
      and (if L.State = Idle then L.Money.Held = 0
           else L.Money.Held = L.Grant and L.Money.Spent = L.Frozen));
   function Token (L : Lane) return Word is (2 * L.Money.Key + L.Id);

   procedure Init (L : out Lane; Id, Hz, Grant : Word)
     with Global => null, Export, Convention => C, External_Name => "lane_init";

   function Offer (L : in out Lane; Endpoint, Funding, Now : Word) return Word
     with Global => null, Side_Effects, Export, Convention => C,
       External_Name => "lane_offer",
       Post => (if Offer'Result /= 0 then Valid_Lane (L)
                 and L.State = Waiting and L.Id = L'Old.Id
                 and Endpoint = 1 and Funding = 2 + L.Id
                 and L.Money.Spent = L'Old.Money.Spent
                 and Total (L.Money) = Total (L'Old.Money)
                 and Offer'Result = L.Money.Key
                else L = L'Old);

   function Bind (L : in out Lane; Key, Rank, Now : Word) return Word
     with Global => null, Side_Effects, Export, Convention => C,
       External_Name => "lane_bind",
       Post => (if Bind'Result /= 0 then Valid_Lane (L)
                 and L'Old.State = Waiting and L.State = Running
                 and L.Money = L'Old.Money and Key = L.Money.Key
                 and Bind'Result = L.Money.Held and L.Money.Spent = L.Frozen
                else L = L'Old);

   -- At expiration the entire grant has been consumed. A waiter refused
   -- before binding gets every tick back. Neither can inherit a reply.
   type Status is (Answer, Expired, Busy);
   function Finish (L : in out Lane; Tag, Elapsed, Code, Now : Word) return Word
     with Global => null, Side_Effects, Export, Convention => C,
       External_Name => "lane_finish",
       Post => (if Finish'Result = 1 then Valid_Lane (L) and L.State = Idle
                  and Tag = Token (L'Old) and L.Money.Held = 0
                  and L.Money.Wakes = L'Old.Money.Wakes + 1
                  and Total (L.Money) = Total (L'Old.Money)
                  and (if Code = Status'Pos (Busy) then L'Old.State = Waiting
                         and L.Money.Spent = L'Old.Money.Spent
                         and L.Money.Available = L'Old.Money.Available + L'Old.Grant
                       else L'Old.State = Running and L.Money.Spent =
                         L'Old.Money.Spent + Word'Min (Elapsed, L'Old.Grant))
                else L = L'Old);

   procedure Summarize (L : Lane; Result : out Report)
     with Global => null, Export, Convention => C, External_Name => "lane_summary";
end Passive;
