with Pages; use Pages;
--  Two independent synchronous EL0 children. Authority to call a child
--  stays with the issuer. Neither disk nor CPU credit is shared.
package Disk_Service with SPARK_Mode is
   type Endpoint is (Ledger, Collection);
   function Input (E : Endpoint) return Word;
   function Output (E : Endpoint) return Word;
   procedure Open (E : Endpoint; Rate, PC : Word);
   procedure Run (E : Endpoint);
   procedure Close (E : Endpoint);
   function Remaining (E : Endpoint) return Word;
   function Renewals (E : Endpoint) return Word;
end Disk_Service;
