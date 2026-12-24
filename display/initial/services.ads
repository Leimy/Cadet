with Pages; use Pages;
package Services with SPARK_Mode is
   --  One page for the serial endpoint and one for the scheduler group.
   Shared : constant Word := 16#4016_0000#;
   Serial_Page : constant Word := Shared + 14 * 4096;
   Queues : constant Word := Shared + 15 * 4096;
   function Box (CPU : Word) return Word is (Queues + CPU * 64);
   function Entry_At (CPU, Channel : Word) return Word is
     (Box (CPU) + 32 + Channel * 8);
   Max_Turn : constant Word := 2 ** 31 - 1;
   Paused : constant Word := 6;
   No_Time : constant Word := 3;

   procedure Require (OK : Boolean);
   procedure Call (Op, Id : Word; A, B, D : Word := 0);
   procedure Schedule (CPU, Hz : Word);
   procedure Serial;
   TX : constant Word := Serial_Page + 32;

   --  State belongs to the caller. No cross-address-space Ada pointers.
   type Link is record
      Id, Unsent, Next, Available, Cutoffs, Renewals, Turns : Word;
   end record;
   procedure Flush (Port : in out Link);
   procedure Send (Port : in out Link; Value : Word);
   procedure Receive (Port : in out Link; Value : out Word);
end Services;
