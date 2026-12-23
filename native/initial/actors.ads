with Grants; use Grants;
package Actors with SPARK_Mode is
   type Receipt is record
      Code, Value, Remaining, Returned : Word;
   end record with Convention => C;

   --  Synchronous creation. The caller resumes with a terminal receipt.
   procedure Create (Handle, Mask, Spare, Amount, Arg : Word; R : out Receipt)
     with Import, Convention => C, External_Name => "create",
          Global => null, Always_Terminates;
   Port : Word with Import, Volatile, Async_Readers, Effective_Writes;
   procedure Put (S : String) with Global => (In_Out => Port);
   procedure Put (N : Word) with Global => (In_Out => Port);

   --  The same address in every instance. Test both template initialization
   --  and isolation while nested invocations modify this word.
   Initial : constant Word := 16#CA_DE_71#;
   Marker : Word := Initial with Volatile;
end Actors;
