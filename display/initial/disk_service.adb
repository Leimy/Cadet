with Services; use Services;
with Desktop_Ports; use Desktop_Ports;
with Keeper_Policy;
package body Disk_Service with SPARK_Mode is
   type State is record
      Id, Hz, Sequence, Credit, Recoveries : Word;
   end record;
   Children : array (Endpoint) of State := (others => (others => 0));
   function Page (E : Endpoint) return Word is (18 + 2 * Endpoint'Pos (E));
   function Input (E : Endpoint) return Word is (Shared + Page (E) * 4096);
   function Output (E : Endpoint) return Word is (Input (E) + 4096);
   function Remaining (E : Endpoint) return Word is (Children (E).Credit);
   function Renewals (E : Endpoint) return Word is (Children (E).Recoveries);

   procedure Open (E : Endpoint; Rate, PC : Word) is
      S : State renames Children (E);
      N : constant Word := Endpoint'Pos (E);
      R : Report;
   begin
      Require (S.Id = 0 and PC /= 0 and Rate in 1_000_000 .. 8_000_000_000);
      S.Hz := Rate;
      Startup := (1, 48, 9 + N, 0, Rate, 9 + N, others => 0);
      Control (8, PC, 36 + 2 * N, 0, 0, R);
      Require (R.Status = 0);
      S.Id := R.Value;
      Store (Input (E), 0);
      Store (Output (E), 0);
      Call (9, S.Id, Page (E), 16#400B_3000#, 0);
      Call (9, S.Id, Page (E) + 1, 16#400B_2000#, 1);
      Call (20, S.Id, 1 + 2 * N);
      Call (20, S.Id, 2 + 2 * N);
      S.Credit := Rate / 1000;
      Call (11, S.Id, S.Credit);
   end Open;

   procedure Run (E : Endpoint) is
      S : State renames Children (E);
      R : Report;
      Ack, Result : Word;
      Recovered : Boolean := False;
   begin
      Require (S.Id /= 0 and S.Sequence /= Word'Last);
      S.Sequence := S.Sequence + 1;
      Store (Input (E), S.Sequence);
      Call (17, S.Id);
      loop
         if S.Credit = 0 then
            S.Credit := Keeper_Policy.Reserve (S.Hz, S.Credit, Recovered);
            Require (S.Credit /= 0);
            S.Recoveries := S.Recoveries + 1;
            Recovered := True;
            Call (11, S.Id, S.Credit);
         end if;
         Control (4, S.Id, S.Hz / 500, 0, 0, R);
         Require (R.Status in Paused | No_Time | 7);
         Control (12, S.Id, 0, 0, 0, R);
         Require (R.Status = 0 and R.Value in 1 .. 3 and R.Left <= S.Credit);
         S.Credit := R.Left;
         Ack := Load (Output (E));
         exit when R.Value = 2 or (S.Credit = 0 and Ack = S.Sequence);
      end loop;
      Result := Load (Output (E) + 8);
      Require (Ack = S.Sequence and Result /= Word'Last);
   end Run;

   procedure Close (E : Endpoint) is
      R : Report;
   begin
      Control (13, Children (E).Id, 0, 0, 0, R);
      Require (R.Status = 0 and R.Value = Remaining (E));
   end Close;
end Disk_Service;
