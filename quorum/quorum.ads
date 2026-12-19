with Keel;
with Leases; use Leases;

-- Guest fixture. Only the EL0 controller decides how to use each reply.
package Quorum with SPARK_Mode is
   subtype Word is Keel.Word;
   use type Keel.Word, C.Book;
   type Actor is (Controller, W1, W2, W3, W4, Spare, Callback);
   subtype Worker is Actor range W1 .. W4;
   type Frame is array (0 .. 33) of Word with Component_Size => 64;
   type Frames is array (Actor) of Frame;
   type Report is array (0 .. 15) of Word;
   type Bank is record
      Saved : Frames;
      Next, Timer : Word;
      Stats : Report;
   end record with Convention => C;
   for Bank use record
      Saved at 0 range 0 .. 15231;
      Next at 1904 range 0 .. 63;
      Timer at 1912 range 0 .. 63;
      Stats at 1920 range 0 .. 1023;
   end record;
   type Slices is array (Worker) of Slice;
   type Fixture is record
      Book : C.Book;
      Parts : Slices;
      Running : Actor;
      Hz, Previous, Closed, Remote_Key : Word;
   end record;
   S : Fixture;
   Halt : constant := 2;
   Passed : constant := 1;
   SVC : constant Word := 16#5600_0000#;
   IRQ : constant Word := Word'Last;
   function Offset (Who : Actor) return Word is (Word (Actor'Pos (Who)) * 272);

   procedure Start (Now, Frequency : Word)
     with Export, Convention => C, External_Name => "quorum_start",
       Global => (Output => S), Post => C.Valid (S.Book);

   procedure Dispatch (ESR, Now : Word; F : in out Bank)
     with Export, Convention => C, External_Name => "quorum_dispatch",
       Global => (In_Out => S),
       Post => (if C.Valid (S'Old.Book) then C.Valid (S.Book)
                 and C.Total (S.Book) = C.Total (S'Old.Book))
         and (if not S'Old.Book.Open then S.Book = S'Old.Book)
         and (if S'Old.Book.Open and not S.Book.Open then
                S'Old.Running = Controller and F'Old.Saved (Controller) (2) = 5
                and S.Parts = S'Old.Parts and S.Book.Left (C.Sibling) =
                  S'Old.Book.Left (C.Sibling)
                and F.Next = Offset (Controller)
                and (for all A in Worker => F.Saved (A) = F'Old.Saved (A)
                     and not Runnable (S.Book, S.Parts (A), S'Old.Book.Epoch)));

   procedure Acknowledge (Key, Elapsed, Stopped : Word; F : in out Bank)
     with Export, Convention => C, External_Name => "quorum_ack",
       Global => (In_Out => S),
       Post => (if C.Valid (S'Old.Book) then C.Valid (S.Book)
                 and C.Total (S.Book) = C.Total (S'Old.Book))
         and (if F.Next = Passed then not S.Book.Open
                and S.Book.Left (C.Sibling) = 0 and Key = S.Remote_Key);
end Quorum;
