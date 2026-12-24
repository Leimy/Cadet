with Grants; use Grants;
package Machine with SPARK_Mode is
   --  The architecture entry serializes transitions. EL0 runs in parallel.
   procedure Boot (Hz, Mask, Spare, Milliseconds, Images, Endowment, CPUs, Period_MS : Word)
     with Export, Convention => C, External_Name => "initial_boot";
   procedure Trap (Cause, Elapsed, Processor, Now : Word)
     with Export, Convention => C, External_Name => "initial_trap";
end Machine;
