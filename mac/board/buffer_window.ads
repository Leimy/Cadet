with Pages; use Pages;
--  EL0 window for the opt-in VZ block. The linker supplies the VA.
package Buffer_Window with SPARK_Mode is
   subtype Index is Word range 0 .. 262143;
   type Block is array (Index) of Word with Volatile_Components;
   Data : Block with Import, External_Name => "ipc_data", Async_Readers, Async_Writers;
end Buffer_Window;
