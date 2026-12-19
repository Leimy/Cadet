--  The original pure function specifies the entire observable transition.
package Keel.In_Place with SPARK_Mode, Pure is
   procedure Step (S : in out Context; Here : CPU; Op : Operation; Arg : Word)
     with Global => null,
          Post => S = Keel.Step (S'Old, Here, Op, Arg);
end Keel.In_Place;
