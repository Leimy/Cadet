with Credit;
with Keel; use Keel;

-- The owner CPU serializes these transitions. The group account contains
-- the outstanding credit once. Individual slices limit who may spend it.
package Group_Budget with Pure, SPARK_Mode is
   package C renames Credit;
   use type C.Book;
   type Actor is (Client, W1, W2, W3, W4, Unused, Callback);
   subtype Worker is Actor range W1 .. W4;
   subtype Count is Word range 0 .. 4;
   type Outcome is (Idle, Active, Joined, Canceled);
   type Group is record
      Funds : C.Book;
      Width, Done : Count;
      State : Outcome;
   end record;
   type Slice is record
      Epoch : Word;
      Left : C.Ticks;
      Finished : Boolean;
      Result : Word;
   end record;
   type Children is array (Worker) of Slice;
   type Right is (Empty, Fork, Cancel_Own);
   subtype Slot is Word range 1 .. 8;
   type Slots is array (Slot) of Right;
   Grants : constant array (Actor) of Slots :=
     (Client => (1 => Fork, others => Empty),
      Callback => (2 => Cancel_Own, others => Empty),
      others => (others => Empty));
   function Has (Who : Actor; Id : Word; R : Right) return Boolean is
     (Id in Slot and then Grants (Who) (Id) = R);

   function Live (G : Group; P : Slice; Key : Word) return Boolean is
     (G.State = Active and C.Live (G.Funds, Key) and P.Epoch = Key
      and not P.Finished and G.Done < G.Width);
   function Can_Run (G : Group; P : Slice; Key : Word) return Boolean is
     (Live (G, P, Key) and P.Left > 0 and P.Left <= G.Funds.Left (C.Direct));

   -- The dispatcher selects P from the current actor's identity.
   procedure Charge (G : in out Group; P : in out Slice; Key, Elapsed : Word)
     with Global => null, Pre => C.Valid (G.Funds),
       Post => C.Valid (G.Funds) and C.Total (G.Funds) = C.Total (G'Old.Funds)
         and G.State = G'Old.State and G.Width = G'Old.Width and G.Done = G'Old.Done
         and G.Funds.Left (C.Root) = G'Old.Funds.Left (C.Root)
         and (if Can_Run (G'Old, P'Old, Key) then
                 P = (P'Old.Epoch, P'Old.Left - Word'Min (Elapsed, P'Old.Left),
                      P'Old.Finished, P'Old.Result)
                 and G.Funds.Left (C.Direct) = G'Old.Funds.Left (C.Direct)
                      - Word'Min (Elapsed, P'Old.Left)
                 and G.Funds.Left (C.Spent) = G'Old.Funds.Left (C.Spent)
                      + Word'Min (Elapsed, P'Old.Left)
              else G = G'Old and P = P'Old);

   procedure Complete (G : in out Group; P : in out Slice;
                       Key, Value : Word; OK : out Boolean)
     with Global => null, Pre => C.Valid (G.Funds),
       Post => C.Valid (G.Funds) and C.Total (G.Funds) = C.Total (G'Old.Funds)
         and G.Funds.Left (C.Spent) = G'Old.Funds.Left (C.Spent)
         and (if OK then Live (G'Old, P'Old, Key)
                and P = (Key, 0, True, Value) and not Live (G, P, Key)
                and G.Done = G'Old.Done + 1 and G.Width = G'Old.Width
                and G.Funds.Left (C.Direct) = G'Old.Funds.Left (C.Direct) - P'Old.Left
                and G.Funds.Left (C.Root) = G'Old.Funds.Left (C.Root) + P'Old.Left
                and (if G.Done = G.Width then G.State = Joined and not G.Funds.Open
                     else G.State = Active and C.Live (G.Funds, Key))
              else G = G'Old and P = P'Old);

   -- No access to the worker array, register bank or result storage.
   procedure Cancel (G : in out Group; Who : Actor; Key, Id : Word; OK : out Boolean)
     with Global => null, Pre => C.Valid (G.Funds),
       Post => (OK = (G'Old.State = Active and Has (Who, Id, Cancel_Own)
                       and C.Live (G'Old.Funds, Key)))
         and C.Valid (G.Funds) and C.Total (G.Funds) = C.Total (G'Old.Funds)
         and (if OK then G.State = Canceled and not G.Funds.Open
                and G.Done = G'Old.Done and G.Width = G'Old.Width
                and G.Funds.Epoch = Key + 1 and C.Outstanding (G.Funds) = 0
                and G.Funds.Left (C.Spent) = G'Old.Funds.Left (C.Spent)
                and G.Funds.Left (C.Root) = G'Old.Funds.Left (C.Root)
                    + C.Outstanding (G'Old.Funds)
              else G = G'Old);
end Group_Budget;
