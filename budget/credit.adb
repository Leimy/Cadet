package body Credit with SPARK_Mode is
   procedure Issue (B : in out Book; Amount : Word; OK : out Boolean) is
   begin
      OK := not B.Open and B.Epoch /= 0 and Amount in 1 .. B.Left (Root);
      if OK then
         B.Left (Root) := B.Left (Root) - Amount;
         B.Left (Direct) := Amount;
         B.Open := True;
      end if;
   end Issue;

   procedure Delegate (B : in out Book; Seen, Amount : Word; OK : out Boolean) is
   begin
      OK := Live (B, Seen) and not B.Forwarded and Amount in 1 .. B.Left (Direct);
      if OK then
         B.Left (Direct) := B.Left (Direct) - Amount;
         B.Left (Nested) := Amount;
         B.Forwarded := True;
      end if;
   end Delegate;

   procedure Charge (B : in out Book; From : Borrower; Elapsed : Word) is
      Cost : constant Word := Word'Min (Elapsed, B.Left (From));
   begin
      B.Left (From) := B.Left (From) - Cost;
      B.Left (Spent) := B.Left (Spent) + Cost;
   end Charge;

   procedure Revoke (B : in out Book; Seen : Word; OK : out Boolean) is
   begin
      OK := Live (B, Seen);
      if OK then
         B.Epoch := B.Epoch + 1;
         B.Open := False;
         B.Forwarded := False;
         B.Left (Root) := B.Left (Root) + Outstanding (B);
         B.Left (Direct) := 0;
         B.Left (Nested) := 0;
      end if;
   end Revoke;
end Credit;
