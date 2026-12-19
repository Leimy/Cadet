package Traps with SPARK_Mode, Pure is
   type Word is mod 2 ** 64;
   --  Saved X0..X30 followed by one kernel-only word at offset 248.
   type Frame is array (0 .. 31) of Word
     with Convention => C, Component_Size => 64;

   Payload  : constant := 0;
   Status   : constant := 1;
   Number   : constant := 8;
   Action   : constant := 31;
   Resume   : constant Word := 0;
   Passed   : constant Word := 1;
   Stop     : constant Word := 2;
   Echo     : constant Word := 0;
   Ok       : constant Word := 0;
   Unknown  : constant Word := 1;

   --  AArch64 SVC, 32-bit instruction, immediate 0 for the syscall ABI.
   --  Immediate 1 with a cookie is reserved for ending this boot test.
   Syscall  : constant Word := 16#5600_0000#;
   Finish   : constant Word := 16#5600_0001#;
   Cookie   : constant Word := 16#CAFE#;

   procedure Dispatch (ESR : Word; F : in out Frame)
     with Export, Convention => C, External_Name => "dispatch",
          Global => null,
          Post => (for all I in 2 .. 30 => F (I) = F'Old (I)),
          Contract_Cases =>
            (ESR = Syscall and F (Number) = Echo =>
               F (Action) = Resume and F (Status) = Ok
               and F (Payload) = F'Old (Payload),
             ESR = Syscall and F (Number) /= Echo =>
               F (Action) = Resume and F (Status) = Unknown
               and F (Payload) = 0,
             ESR = Finish and F (Payload) = Cookie =>
               F (Action) = Passed,
             others => F (Action) = Stop);
end Traps;
