with Keel; use Keel;

--  Executable test and a composition proof for every 64-bit payload.
function Exercise (Payload : Word) return Word
  with SPARK_Mode, Global => null, Post => Exercise'Result = Payload
is
   S : Context := (0, Client, 500, 0, 0);
begin
   S := Step (S, 0, Call, Payload);
   S := Step (S, 0, Charge, 125);
   S := Step (S, 0, Cancel, 1);
   S := Step (S, 0, Call, Payload);
   S := Step (S, 0, Reply, 1);  -- delayed reply after cancellation
   S := Step (S, 1, Reply, 2);  -- right ticket, wrong CPU
   if S /= (0, Server, 375, 2, Payload) then
      return not Payload;
   end if;

   S := Step (S, 0, Reply, 2);
   if S /= (0, Client, 375, 2, Payload) then
      return not Payload;
   end if;

   S := Step (S, 0, Charge, Word'Last);
   S := Step (S, 0, Call, 0);  -- exhausted
   if S /= (0, Client, 0, 2, Payload) then
      return not Payload;
   end if;
   return S.Message;
end Exercise;
