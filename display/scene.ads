with Registers; use Registers;
package Scene with SPARK_Mode is
   procedure Render (Theme : Word) with Export, Convention => C, External_Name => "render";
end Scene;
