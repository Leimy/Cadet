with Grants; use Grants;
package Actors with SPARK_Mode is
   type Receipt is record
      Code, Value, Remaining, Returned : Word;
   end record with Convention => C;

   Kernel : Word with Import, Volatile, Async_Readers, Async_Writers, Effective_Writes;
   --  Four register results. Only a successful creation returns an identity.
   --  Run reports a disposition. Collect returns the terminal value/refund.
   procedure Create (Handle, Mask, Spare, Amount, Arg, Program : Word; R : out Receipt)
     with Import, Convention => C, External_Name => "create",
          Global => (In_Out => Kernel), Always_Terminates;
   procedure Delegate (Id, To : Word; R : out Receipt)
     with Import, Convention => C, External_Name => "delegate",
          Global => (In_Out => Kernel), Always_Terminates;
   procedure Run (Id, Limit : Word; R : out Receipt)
     with Import, Convention => C, External_Name => "run",
          Global => (In_Out => Kernel), Always_Terminates;
   procedure Collect (Id : Word; R : out Receipt)
     with Import, Convention => C, External_Name => "collect",
          Global => (In_Out => Kernel), Always_Terminates;
   procedure Yield with Import, Convention => C, External_Name => "yield",
          Global => (In_Out => Kernel), Always_Terminates;
   --  The original synchronous interface is now a user-mode convenience.
   procedure Launch (Handle, Mask, Spare, Amount, Arg : Word; R : out Receipt);
   Port : Word with Import, Volatile, Async_Readers, Effective_Writes;
   procedure Put (S : String) with Global => (In_Out => Port);
   procedure Put (N : Word) with Global => (In_Out => Port);

   --  The same address in every instance. Test both template initialization
   --  and isolation while nested invocations modify this word.
   Initial : constant Word := 16#CA_DE_71#;
   Marker : Word := Initial with Volatile;
end Actors;
