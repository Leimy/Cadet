with Keel; use Keel;

--  Original single-slot experiment. The caps probe substitutes a real table.
package Authority with SPARK_Mode is
   type Table is null record;
   Grants : Table := (null record);
   function Can_Call (T : Table; Selector : Word) return Boolean is
     (Selector = 1);
end Authority;
