with Keel; use Keel;
with Chain; use Chain;

package Handoff with SPARK_Mode is
   type Frame is array (0 .. 33) of Word with Component_Size => 64;
   type Frames is array (Actor) of Frame;
   type Launch is record
      SP, PC : Word;
   end record;
   type Entries is array (Mux .. Compiler) of Launch;
   type Bank is record
      Saved : Frames;
      Next, Timer : Word;
      Entry_Points : Entries;
      Control : Frame;
      Handler : Launch;
   end record with Convention => C;
   for Bank use record
      Saved        at   0 range 0 .. 6527;
      Next         at 816 range 0 .. 63;
      Timer        at 824 range 0 .. 63;
      Entry_Points at 832 range 0 .. 255;
      Control      at 864 range 0 .. 2175;
      Handler      at 1136 range 0 .. 127;
   end record;

   Initial : constant Word := 2 ** 40;
   State : Chain.Context;
   Previous, Target, Armed : Word;
   Manual : Boolean;
   Control_Offset : constant Word := 864;
   Syscall : constant Word := 16#5600_0000#;
   Finish  : constant Word := 16#5600_0001#;
   Timer_IRQ : constant Word := Word'Last;
   Halt : constant Word := 2;
   Passed : constant Word := 1;
   function Offset (Who : Actor) return Word is (Word (Actor'Pos (Who)) * 272);

   procedure Start (Now, Rounds : Word)
     with Export, Convention => C, External_Name => "ipc_start",
       Global => (Output => (State, Previous, Target, Armed, Manual)),
       Post => State = (Idle, 0, Initial) and Previous = Now
         and Target = Rounds and Armed = 0 and not Manual;

   function Requests_Cancel (B : Bank; ESR, Ticket : Word; Via_Handler : Boolean)
                              return Boolean is
     (Ticket /= 0 and
       ((ESR = Timer_IRQ and not Via_Handler) or
        (ESR = Syscall and B.Next = Control_Offset and Via_Handler
         and B.Control (8) = 3 and B.Control (1) = Ticket
         and Has (Chain.Client, B.Control (2), Cancel_Own))));

   procedure Dispatch (ESR, Now : Word; B : in out Bank)
     with Export, Convention => C, External_Name => "ipc_dispatch",
       Global => (Input => Target, In_Out => (State, Previous, Armed, Manual)),
       Post => Previous = Now and B.Entry_Points = B'Old.Entry_Points
         and State.Remaining = State'Old.Remaining -
           Word'Min (State'Old.Remaining, Now - Previous'Old)
         and (if State.Remaining = 0 then B.Next = Halt)
         and (if B.Next not in Halt | Passed | Control_Offset then
                 B.Next = Offset (Owner (State.At_Phase)))
         and (if B.Next = Control_Offset then
               State.At_Phase = State'Old.At_Phase and State.Root = State'Old.Root)
         and (if ESR = Syscall and B'Old.Next = Control_Offset
               and not Requests_Cancel (B'Old, ESR, Armed'Old, Manual'Old)
               and State.Remaining > 0 then
                B.Next = Control_Offset and Armed = Armed'Old and B.Saved = B'Old.Saved
                and B.Control (1) = 0)
         and (if Requests_Cancel (B'Old, ESR, Armed'Old, Manual'Old)
               and Armed'Old = State'Old.Root
               and Armed'Old /= 0 and State'Old.At_Phase /= Idle
               and State.Remaining > 0 then
                State.At_Phase = Idle and State.Root = State'Old.Root
                and B.Next = Offset (Chain.Client) and Armed = 0
                and B.Saved (Chain.Client) (1) = 0
                and B.Saved (Chain.Client) (0) = (if Manual'Old then 2 else 1)
                and (for all A in Mux .. Compiler =>
                  B.Saved (A) (32) = B.Entry_Points (A).PC
                  and B.Saved (A) (31) = B.Entry_Points (A).SP));
end Handoff;
