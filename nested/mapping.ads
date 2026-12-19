with Pages; use Pages;
package Mapping with SPARK_Mode, Pure is
   --  Three user stacks at pages 8..10. Up to three roots at 11,14,17.
   procedure Build (T : out Tables; Base, Domain : Word)
     with Export, Convention => C, External_Name => "map_three",
       Global => null,
       Pre => Domain <= 3 and Base < 2 ** 36 and Base mod Page_Size = 0
         and Base mod (2 ** 21) <= 2 ** 21 - 20 * Page_Size;
end Mapping;
