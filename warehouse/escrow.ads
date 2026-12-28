--  Inventory policy in the two EL0 SQLite actors. Each actor serializes
--  one row. The trusted owner relays only issued and sealed records.
package Escrow with Pure, SPARK_Mode is
   type Word is mod 2 ** 64 with Size => 64;
   Stock : constant Word := 100;
   Limit : constant Word := 2 ** 63 - 1;

   Applied   : constant Word := 0;
   Duplicate : constant Word := 1;
   Stale     : constant Word := 2;
   Conflict  : constant Word := 3;
   Short     : constant Word := 4;
   Closed    : constant Word := 5;
   Invalid   : constant Word := 6;
   Snapshot  : constant Word := 7;

   --  At most 100 positive orders can fit in one allocation. Position
   --  is the order number. Zero marks the unused tail.
   type Quantity is mod 256 with Size => 8;
   type Batch is array (Word range 1 .. Stock) of Quantity with Convention => C;
   function Total (Items : Batch) return Word;

   --  Only one open allocation for this lot. Origin can still sell its
   --  own free stock. Settled is the most recent close receipt.
   type Origin is record
      Epoch, Holder, Held, Sold, Settled, Orders, Last : Word;
      Items : Batch;
   end record with Convention => C;
   function Valid (S : Origin) return Boolean is
     (S.Epoch in 1 .. Limit and S.Holder <= Limit and
      S.Held <= Stock and S.Sold <= Stock and S.Held + S.Sold <= Stock and
      S.Settled <= S.Sold and (if S.Held > 0 then S.Holder > 0) and
      S.Orders <= S.Sold and S.Last <= S.Sold);

   Issue : constant Word := 1;
   Reconcile : constant Word := 2;
   Sell_Here : constant Word := 3;
   procedure Station (S : in out Origin; Op, Who, Gen, Id, Qty : Word;
                      Result : out Word; Items : Batch)
     with Export, Convention => C, External_Name => "widget_station", Global => null,
       Post => (if Result = Duplicate and Op = Issue then
                  Gen = S.Epoch and Who = S.Holder and Qty = S.Held and Qty > 0)
               and (if Result = Duplicate and Op = Reconcile then
                  Gen + 1 = S.Epoch and Who = S.Holder and Qty = S.Settled and S.Held = 0
                  and S.Items = Items)
               and (if Result /= Applied then S = S'Old else
                  Valid (S) and S.Sold >= S'Old.Sold and
                  Gen = S'Old.Epoch and
                  (if Op = Issue then
                     S'Old.Held = 0 and S.Held = Qty and S.Sold = S'Old.Sold
                     and S.Epoch = Gen and S.Holder = Who
                   elsif Op = Reconcile then
                     S'Old.Held > 0 and Who = S'Old.Holder and Qty <= S'Old.Held
                     and S.Sold = S'Old.Sold + Qty and S.Held = 0
                     and S.Epoch = Gen + 1 and S.Epoch > Gen
                     and S.Items = Items and Total (Items) = Qty
                   else Op = Sell_Here and S.Held = S'Old.Held
                     and S.Sold = S'Old.Sold + Qty and S.Epoch = Gen
                     and S.Orders = Id and Id > S'Old.Orders));

   Empty : constant Word := 0;
   Active : constant Word := 1;
   Sealed : constant Word := 2;
   type Wallet is record
      Epoch, Holder, Phase, Granted, Sold, Orders, Last : Word;
      Items : Batch;
   end record with Convention => C;
   function Valid (W : Wallet) return Boolean is
     (W.Epoch <= Limit and W.Holder <= Limit and W.Phase <= Sealed and
      W.Sold <= W.Granted and W.Granted <= Stock and
      W.Orders <= W.Sold and W.Last <= W.Sold and
      (if W.Phase = Empty then W.Granted = 0
       else W.Epoch > 0 and W.Granted > 0 and W.Holder > 0));

   Enroll : constant Word := 1;
   Install : constant Word := 2;
   Sell : constant Word := 3;
   Seal : constant Word := 4;
   Compact : constant Word := 5;
   procedure Warehouse (W : in out Wallet; Op, Who, Gen, Id, Qty : Word;
                        Result : out Word)
     with Export, Convention => C, External_Name => "widget_warehouse", Global => null,
       Post => (if Result = Duplicate and Op = Sell then
                  W.Phase = Active and Gen = W.Epoch and Who = W.Holder
                  and Id = W.Orders and Qty = W.Last)
               and (if Result /= Applied then W = W'Old else
                  Valid (W) and W.Holder = Who and W.Epoch >= W'Old.Epoch and
                  (if Op = Enroll then W'Old.Holder = 0 and W.Granted = 0
                   elsif Op = Install then W'Old.Phase = Empty and W.Epoch = Gen
                     and Gen > W'Old.Epoch and W.Granted = Qty and W.Sold = 0
                   elsif Op = Sell then W'Old.Phase = Active and W.Phase = Active
                     and Gen = W'Old.Epoch and W.Epoch = Gen and W.Sold = W'Old.Sold + Qty
                     and W.Granted = W'Old.Granted and Id > W'Old.Orders and W.Orders = Id
                     and Id in Batch'Range and Word (W.Items (Id)) = Qty
                     and (for all I in Batch'Range => (if I /= Id then W.Items (I) = W'Old.Items (I)))
                   elsif Op = Seal then W'Old.Phase = Active and W.Phase = Sealed
                     and W.Sold = W'Old.Sold and W.Epoch = W'Old.Epoch
                     and W.Items = W'Old.Items and Total (W.Items) = W.Sold
                   else Op = Compact and W'Old.Phase = Sealed and W.Phase = Empty
                     and W.Epoch = W'Old.Epoch and W.Granted = 0
                     and W.Items = (Batch'Range => 0)));
end Escrow;
