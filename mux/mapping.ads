with Pages; use Pages;
package Mapping with SPARK_Mode, Pure is
   --  Stacks 9..13, five roots starting at 14, shared UART L2 at 29.
   procedure Build (T : out Tables; Base, Domain : Word)
     with Export, Convention => C, External_Name => "map_mux",
       Global => null,
       Pre => Domain <= 5 and Base / 2 ** 30 = 1 and Base mod Page_Size = 0
         and Base mod (2 ** 21) <= 2 ** 21 - 30 * Page_Size;
end Mapping;
