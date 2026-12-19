with Keel; use Keel;

package Inputs with Pure is
   type Event is record
      Control, Arg : Word;
   end record;
   for Event use record
      Control at 0 range 0 .. 63;
      Arg     at 8 range 0 .. 63;
   end record;
   type Trace is array (1 .. 9) of Event;
   for Trace'Component_Size use 128;
end Inputs;
