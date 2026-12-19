--  One scheduling context shared by a caller and a passive server.
--  The caller of Step must serialize updates to this context.
package Keel with SPARK_Mode, Pure is
   type Word is mod 2 ** 64;
   type Call_Id is range 0 .. 2 ** 63 - 1;
   type CPU is range 0 .. 255;
   type Holder is (Client, Server);
   type Operation is (Call, Charge, Reply, Cancel);

   type Context is record
      Home      : CPU;
      Owner     : Holder;
      Remaining : Word;
      Ticket    : Call_Id;
      Message   : Word;
   end record;

   --  Here and Op are trusted dispatch inputs. A ticket detects stale
   --  requests within this context. It does not authenticate a caller.
   function Step (S : Context; Here : CPU; Op : Operation;
                  Arg : Word) return Context
     with Global => null,
          Post => Step'Result.Home = S.Home
            and then Step'Result.Remaining <= S.Remaining,
          Contract_Cases =>
            (Here /= S.Home => Step'Result = S,
             Here = S.Home and then Op = Call =>
               (if S.Owner = Client and S.Remaining > 0 and S.Ticket < Call_Id'Last
                then Step'Result =
                  (S.Home, Server, S.Remaining, S.Ticket + 1, Arg)
                else Step'Result = S),
             Here = S.Home and then Op = Charge =>
               Step'Result =
                 (S.Home, S.Owner, (if Arg >= S.Remaining then 0
                                    else S.Remaining - Arg), S.Ticket, S.Message),
             Here = S.Home and then (Op in Reply | Cancel) =>
               (if S.Owner = Server and Arg = Word (S.Ticket)
                then Step'Result =
                  (S.Home, Client, S.Remaining, S.Ticket, S.Message)
                else Step'Result = S));
end Keel;
