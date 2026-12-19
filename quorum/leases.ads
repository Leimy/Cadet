with Credit;
with Keel; use Keel;

-- Serialized by the owner CPU. Direct covers local slices, Sibling is a
-- separate reservation held until a remote stop is acknowledged.
package Leases with Pure, SPARK_Mode is
   package C renames Credit;
   use type C.Book;
   type Slice is record
      Epoch : Word;
      Left : C.Ticks;
   end record;
   function Runnable (B : C.Book; S : Slice; Key : Word) return Boolean is
     (C.Live (B, Key) and S.Epoch = Key and S.Left > 0 and S.Left <= B.Left (C.Direct));

   -- Charge a stopped interval. A return also consumes the one-shot right
   -- and refunds the unused part of this slice. Payloads live in IPC frames.
   procedure Stop (B : in out C.Book; S : in out Slice; Key, Elapsed : Word;
                   Returning : Boolean; OK : out Boolean)
     with Global => null, Pre => C.Valid (B),
       Post => (OK = Runnable (B'Old, S'Old, Key))
         and C.Valid (B) and C.Total (B) = C.Total (B'Old)
         and B.Left (C.Sibling) = B'Old.Left (C.Sibling)
         and (if OK then C.Live (B, Key)
                and B.Left (C.Spent) = B'Old.Left (C.Spent) + Word'Min (Elapsed, S'Old.Left)
                and (if Returning then S = (0, 0)
                       and B.Left (C.Direct) = B'Old.Left (C.Direct) - S'Old.Left
                       and B.Left (C.Root) = B'Old.Left (C.Root) +
                         (S'Old.Left - Word'Min (Elapsed, S'Old.Left))
                     else S.Left = S'Old.Left - Word'Min (Elapsed, S'Old.Left)
                       and S.Epoch = Key and B.Left (C.Root) = B'Old.Left (C.Root))
              else B = B'Old and S = S'Old);

   procedure Reserve (B : in out C.Book; S : in out Slice; Key : Word; OK : out Boolean)
     with Global => null, Pre => C.Valid (B),
       Post => C.Valid (B) and C.Total (B) = C.Total (B'Old)
         and (if OK then C.Live (B, Key) and S = (0, 0)
                and B.Left (C.Sibling) = S'Old.Left
                and B.Left (C.Direct) = B'Old.Left (C.Direct) - S'Old.Left
                and B.Left (C.Root) = B'Old.Left (C.Root)
              else B = B'Old and S = S'Old);

   -- Trusted CPU-to-CPU acknowledgement. Never callable by an EL0 worker.
   procedure Settle (B : in out C.Book; Key, Elapsed : Word; OK : out Boolean)
     with Global => null, Pre => C.Valid (B),
       Post => C.Valid (B) and C.Total (B) = C.Total (B'Old)
         and (OK = (not B'Old.Open and Key /= 0 and B'Old.Epoch = Key + 1
                    and B'Old.Left (C.Sibling) > 0))
         and (if OK then not B.Open and B.Left (C.Sibling) = 0
                and B.Left (C.Spent) = B'Old.Left (C.Spent)
                    + Word'Min (Elapsed, B'Old.Left (C.Sibling))
                and B.Left (C.Root) = B'Old.Left (C.Root)
                    + (B'Old.Left (C.Sibling) - Word'Min (Elapsed, B'Old.Left (C.Sibling)))
              else B = B'Old);
end Leases;
