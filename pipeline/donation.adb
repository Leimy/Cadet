package body Donation with SPARK_Mode is
   procedure Forward (D : in out Context; Who : Actor; Key, Id : Word; OK : out Boolean) is
      Target : constant Actor := Destination (Who, Id);
   begin
      OK := Can_Run (D, Who, Key) and Target in Server and Target /= Who;
      if OK then D.Holder := Target; end if;
   end Forward;

   procedure Charge (D : in out Context; Who : Actor; Key, Ticks : Word) is
   begin
      if Can_Run (D, Who, Key) then
         Credit.Charge (D.Funds, Credit.Direct, Ticks);
      end if;
   end Charge;

   procedure Close (D : in out Context; Who : Actor; Op : Operation;
                    Key, Id : Word; OK : out Boolean) is
   begin
      OK := Allowed (D, Who, Op, Key, Id);
      if OK then
         Credit.Revoke (D.Funds, Key, OK);
         D.Holder := Client;
         D.State := (if Op = Reply then Replied else Canceled);
      end if;
   end Close;
end Donation;
