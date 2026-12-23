with Grants; use Grants;
package Machine with SPARK_Mode is
   --  One execution chain. EL1 enters with asynchronous exceptions masked.
   procedure Boot (Hz, Mask, Spare, Milliseconds, Images : Word)
     with Export, Convention => C, External_Name => "initial_boot";
   procedure Trap (Cause, Elapsed : Word)
     with Export, Convention => C, External_Name => "initial_trap";
end Machine;
