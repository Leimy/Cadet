with Keel;
with Receipt; use Receipt;
-- One published loan per caller. The port arbitrates queued -> bound
-- against queued -> withdrawn before granting exclusive access.
package Dispatch with SPARK_Mode is
   subtype Word is Keel.Word;
   use type Keel.Word;
   -- Zero means idle or exhausted. A domain must retire before reuse.
   function Next_Epoch (Last : Word) return Word
     with Export, Convention => C, External_Name => "next_epoch", Global => null,
          Post => (if Last = Word'Last then Next_Epoch'Result = 0
                   else Next_Epoch'Result = Last + 1 and Next_Epoch'Result > Last);

   function Applies (Notice, Active : Word) return Word
     with Export, Convention => C, External_Name => "applies", Global => null,
          Post => Applies'Result = (if Active /= 0 and Notice = Active then 1 else 0);

   type Loan is record
      Money : Account;
      Id, Used : Word;
   end record with Convention => C;
   pragma Compile_Time_Error (Loan'Size > 64 * 8, "loan exceeds slot");
   function Live (L : Loan) return Boolean is
     (Valid (L.Money) and L.Id in 1 .. 3 and L.Used < L.Money.Held
      and L.Money.Held < 2 ** 31 and L.Money.Key = 1);

   function Offer (L : out Loan; Id, Funding, Grant : Word) return Word
     with Export, Convention => C, External_Name => "offer", Global => null,
          Side_Effects,
          Post => (if Offer'Result = 1 then Live (L) and L.Id = Id
                     and Funding = Id + 1 and L.Used = 0 and L.Money.Held = Grant
                     and L.Money.Spent = 0);

   -- The port must first claim a still-queued slot for withdrawal.
   function Withdraw (L : in out Loan; Caller, Key : Word) return Word
     with Export, Convention => C, External_Name => "withdraw",
          Global => null, Side_Effects,
          Post => (if Withdraw'Result = 1 then Live (L'Old)
                     and Caller = L'Old.Id and Key = L'Old.Money.Key
                     and L'Old.Used = 0 and L.Used = 0
                     and Valid (L.Money) and L.Money.Held = 0
                     and L.Money.Wakes = 1 and L.Money.Spent = L'Old.Money.Spent
                     and L.Money.Available = L'Old.Money.Available + L'Old.Money.Held
                     and Total (L.Money) = Total (L'Old.Money)
                   else L = L'Old);

   -- The endpoint's active call survives timer preemption. The scheduler
   -- may shorten a quantum but cannot change the payer or extend the loan.
   function Select_Slice (L : Loan; Owner : in out Word; Quantum : Word)
                          return Word
     with Export, Convention => C, External_Name => "select_slice",
          Global => null, Side_Effects,
          Post => (if Select_Slice'Result > 0 then Live (L)
                     and (Owner'Old = 0 or Owner'Old = L.Id) and Owner = L.Id
                     and Select_Slice'Result <= Quantum
                     and Select_Slice'Result <= L.Money.Held - L.Used
                   else Owner = Owner'Old);

   -- 0 refused, 1 preempted, 2 replied, 3 exhausted (park the server).
   function Stop (L : in out Loan; Owner : in out Word;
                  Elapsed, Reply_Tag : Word) return Word
     with Export, Convention => C, External_Name => "stop_slice",
          Global => null, Side_Effects,
          Post => (if Stop'Result = 0 then Owner = Owner'Old and L = L'Old
                   else Owner'Old = L.Id and L.Id = L'Old.Id
                     and Valid (L.Money) and Total (L.Money) = Total (L'Old.Money)
                     and L.Used = L'Old.Used +
                       Word'Min (Elapsed, L'Old.Money.Held - L'Old.Used)
                     and (if Stop'Result = 1 then Live (L) and Owner = L.Id
                            and L.Money = L'Old.Money and Reply_Tag = 0
                          else L.Money.Held = 0 and L.Money.Wakes = 1
                            and L.Money.Spent = L'Old.Money.Spent + L.Used
                            and (if Stop'Result = 2 then Owner = 0
                                   and Reply_Tag = L.Id
                                 else Owner = L.Id and L.Used = L'Old.Money.Held)));
end Dispatch;
