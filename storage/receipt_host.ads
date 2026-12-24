with System;
with Receipt_Store;
package Receipt_Host with SPARK_Mode, Preelaborate is
   type Argument is access all Receipt_Store.Name;
   type Arguments is array (0 .. 8) of Argument;
   function Main (Count : Integer; Args : access Arguments) return Integer
     with Export, Side_Effects, Convention => C, External_Name => "main";
end Receipt_Host;
