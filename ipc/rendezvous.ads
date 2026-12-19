with Authority;
with Keel; use Keel;

package Rendezvous with SPARK_Mode is
   --  X0..X30, SP_EL0, ELR_EL1, SPSR_EL1. Only X0 and X1 are IPC data.
   type Frame is array (0 .. 33) of Word with Component_Size => 64;
   type Bank is record
      Caller, Service : Frame;
      Next : Word;
   end record with Convention => C;
   for Bank use record
      Caller  at   0 range 0 .. 2175;
      Service at 272 range 0 .. 2175;
      Next    at 544 range 0 .. 63;
   end record;

   Call_Op  : constant Word := 1;
   Reply_Op : constant Word := 2;
   function Allowed (S : Context; B : Bank) return Boolean is
     (S.Home = 0 and then S.Remaining > 0 and then
       (case S.Owner is
           when Client => B.Caller (8) = Call_Op and Authority.Can_Call (Authority.Grants, B.Caller (1))
             and S.Ticket < Call_Id'Last,
           when Server => B.Service (8) = Reply_Op and S.Ticket > 0
             and B.Service (1) = Word (S.Ticket)));

   procedure Transfer (S : in out Context; B : in out Bank)
     with Global => (Input => Authority.Grants),
       Post => S.Remaining = S'Old.Remaining and S.Home = S'Old.Home
         and (for all I in 2 .. 33 =>
           B.Caller (I) = B'Old.Caller (I) and B.Service (I) = B'Old.Service (I)),
       Contract_Cases =>
         (Allowed (S, B) and S.Owner = Client =>
            S = Step (S'Old, 0, Call, B'Old.Caller (0))
            and S.Owner = Server and B.Service (0) = B'Old.Caller (0)
            and B.Service (1) = Word (S.Ticket) and B.Caller = B'Old.Caller,
          Allowed (S, B) and S.Owner = Server =>
            S = Step (S'Old, 0, Reply, B'Old.Service (1))
            and S.Owner = Client and B.Caller (0) = B'Old.Service (0)
            and B.Caller (1) = Word (S.Ticket) and B.Service = B'Old.Service,
          not Allowed (S, B) and S.Owner = Client =>
            S = S'Old and B.Service = B'Old.Service
            and B.Caller (0) = 0 and B.Caller (1) = 0,
          not Allowed (S, B) and S.Owner = Server =>
            S = S'Old and B.Caller = B'Old.Caller
            and B.Service (0) = 0 and B.Service (1) = 0);

   Initial : constant Word := 2 ** 40;
   State : Context;
   Previous, Target : Word;
   procedure Start (Now, Rounds : Word)
     with Export, Convention => C, External_Name => "ipc_start",
       Global => (Output => (State, Previous, Target)),
       Post => State = (0, Client, Initial, 0, 0)
         and Previous = Now and Target = Rounds;

   Syscall : constant Word := 16#5600_0000#;
   Finish  : constant Word := 16#5600_0001#;
   Passed  : constant Word := 1;
   Halt    : constant Word := 2;
   function Offset (Who : Holder) return Word is
     (if Who = Client then 0 else 272);

   procedure Dispatch (ESR, Now : Word; B : in out Bank)
     with Export, Convention => C, External_Name => "ipc_dispatch",
       Global => (Input => (Target, Authority.Grants), In_Out => (State, Previous)),
       Post => Previous = Now and State.Home = State'Old.Home
         and State.Remaining =
           Step (State'Old, 0, Charge, Now - Previous'Old).Remaining
         and (for all I in 2 .. 33 =>
           B.Caller (I) = B'Old.Caller (I) and B.Service (I) = B'Old.Service (I))
         and (if State.Remaining = 0 then B.Next = Halt
              elsif ESR = Syscall then
                B.Next = Offset (State.Owner)
                and (if Allowed (Step (State'Old, 0, Charge, Now - Previous'Old), B'Old)
                     then State.Owner /= State'Old.Owner
                     else State.Owner = State'Old.Owner)
              elsif ESR = Finish and State.Owner = Client and B.Caller (0) = 16#CAFE#
                and Word (State.Ticket) = Target and State.Remaining < Initial
              then B.Next = Passed
              else B.Next = Halt);
end Rendezvous;
