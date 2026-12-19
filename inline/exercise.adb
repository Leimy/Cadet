with Inputs;
with Keel; use Keel;

--  Benchmark harness. The separate assembly table keeps the events opaque
--  to GNAT without making the context volatile or imposing memory barriers.
function Exercise (Payload : Word; Events : Inputs.Trace) return Word is
   S : Context := (0, Client, 500, 0, 0);
begin
   for I in Events'Range loop
      declare
         E    : constant Inputs.Event := Events (I);
         Here : constant CPU := CPU (E.Control / 256 mod 256);
         Op   : constant Operation := Operation'Val (E.Control mod 4);
      begin
         S := Step (S, Here, Op, E.Arg);
      end;
      if (I = 6 and then S /= (0, Server, 375, 2, Payload))
        or else (I = 7 and then S /= (0, Client, 375, 2, Payload))
      then
         return not Payload;
      end if;
   end loop;
   if S /= (0, Client, 0, 2, Payload) then
      return not Payload;
   end if;
   return S.Message;
end Exercise;
