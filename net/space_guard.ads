--  A successful check authorizes one conditional append at the observed
--  head. The owner must still reject a changed head inside its transaction.
package Space_Guard with Pure, SPARK_Mode is
   type Word is mod 2 ** 64 with Size => 64;
   function Decide (Inherited, Present, Remove, Version, Base, Revision : Word)
                    return Word is
     (if Version > Base then 4
      elsif Inherited = 1 then
         (if Present = 0 then 1 elsif Version /= Revision then 2 else 0)
      elsif Present = 1 or Remove = 1 then 3
      elsif Revision > Base then 1
      else 0)
     with Global => null, Export, Convention => C, External_Name => "space_decide",
          Post => (if Decide'Result = 0 then
                     Revision <= Base and then
                     (if Inherited = 1 then Present /= 0 and Version = Revision
                      else Present /= 1 and Remove /= 1));
end Space_Guard;
