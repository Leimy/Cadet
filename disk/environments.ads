with Channels; use Channels;
package Environments with SPARK_Mode is
   Repl : constant Word := 16#6C70_6572#;
   --  The caller commits the complete record iff the sequence changes.
   procedure Apply (Env : in out Page; Req : Message; Reply : out Message)
     with Global => null, Export, Convention => C, External_Name => "environment_apply";
end Environments;
