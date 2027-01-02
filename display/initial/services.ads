with Platform;
with Pages; use Pages;
with Work_Queues; use Work_Queues;
package Services with SPARK_Mode is
   --  One page for the serial endpoint and one for the scheduler group.
   Shared : constant Word := 16#4018_0000#;
   Serial_Page : constant Word := Shared + 16 * 4096;
   Queues : constant Word := Shared + 17 * 4096;
   function Box (CPU : Word) return Word is (Queues + CPU * 64);
   Coordinator : constant Word := 37;
   Driver : constant Word := 38;
   Gate : constant Word := Queues + 8;
   Shutdown : constant Word := Queues + 16;
   Warm_Ticket : constant Word := Queues + 24;
   Cutoff : constant Word := Queues + 32;
   Renewal : constant Word := Queues + 40;
   --  Each entry contains the fresh actor identity and its current queue
   --  (zero for a new arrival). Only its claimant can change placement.
   function Job (I : Channel) return Word is (Queues + 2304 + Word (I) * 32);
   function Home (I : Channel) return Word is (Job (I) + 8);
   function Steals (CPU : Word) return Word is (Box (CPU) + 24);
   Max_Turn : constant Word := 2 ** 31 - 1;
   Paused : constant Word := 6;
   No_Time : constant Word := 3;

   procedure Require (OK : Boolean);
   procedure Call (Op, Id : Word; A, B, D : Word := 0);
   procedure Connect (CPUs : Word);
   procedure Admit (I : Channel; Id, CPUs : Word);
   procedure Publish (Jobs : Mask; CPUs : Word);
   procedure Drain;
   procedure Schedule (CPU, CPUs, Hz : Word; Observed : Word := 0);
   procedure Serial;
   --  The VZ bridge uses one request at a time. These three words are
   --  rewritten by the supervisor before dispatch, including every retry.
   Batch : constant Word := Serial_Page + 24;
   Incarnation : constant Word := Serial_Page + 32;
   Interrupt_Batch : constant Word := Serial_Page + 40;
   TX : constant Word := Serial_Page + (if Platform.Apple then 48 else 32);

   --  State belongs to the caller. No cross-address-space Ada pointers.
   type Link is record
      Id, Unsent, Next, Available, Cutoffs, Renewals, Turns : Word;
      Sequence, Generation, Interrupt_Next : Word;
   end record;
   procedure Flush (Port : in out Link);
   procedure Send (Port : in out Link; Value : Word);
   --  Arm UART interrupts before reporting no input to a multi-device owner.
   procedure Poll (Port : in out Link; Ready : out Boolean);
   procedure Receive (Port : in out Link; Value : out Word);
end Services;
