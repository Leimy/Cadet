with System; use type System.Address;
with Grants; use Grants;
with Reconciliation; use Reconciliation;
with Receipt_Store; use Receipt_Store;
package body Receipt_Host with SPARK_Mode is
   subtype Address is System.Address;
   function Umask (Mask : Integer) return Integer
     with Import, Convention => C, External_Name => "umask";
   function Legacy (Count : Integer; Args : access Arguments) return Integer
     with Import, Convention => C, External_Name => "store_main";
   function Open (Path : Argument; DB : out Address; Flags : Integer; VFS : Address) return Integer
     with Import, Side_Effects, Convention => C, External_Name => "sqlite3_open_v2";
   function Timeout (DB : Address; Milliseconds : Integer) return Integer
     with Import, Convention => C, External_Name => "sqlite3_busy_timeout";
   function Close (DB : Address) return Integer
     with Import, Convention => C, External_Name => "sqlite3_close";
   function Write (FD : Integer; Data : String; Size : Word) return Word
     with Import, Convention => C, External_Name => "write";
   function Label (A : Argument) return Name is
      V : Name := Empty;
   begin
      for I in V'Range loop
         V (I) := A (I);
         exit when V (I) = Character'Val (0);
      end loop;
      return V;
   end Label;
   function Is_Arg (A : Argument; S : String) return Boolean is
   begin
      for I in S'Range loop
         if A (I) /= S (I) then return False; end if;
      end loop;
      return A (S'Length + 1) = Character'Val (0);
   end Is_Arg;
   function Number (A : Argument) return Word is
      N : Word := 0;
      D : Word;
   begin
      for I in 1 .. 20 loop
         if A (I) = Character'Val (0) then return N; end if;
         if A (I) not in '0' .. '9' then return 0; end if;
         D := Character'Pos (A (I)) - 48;
         if N > (Last_Epoch - D) / 10 then return 0; end if;
         N := 10 * N + D;
      end loop;
      return 0;
   end Number;

   --  Fixed, private console reply: decision, generation, count, ms, ref.
   function Report (R : Reply) return Integer is
      Buf : String (1 .. 144) := (others => ' ');
      N : Natural := 0;
      procedure Add (V : Word) is
         T : Word := V;
         I : Natural := 21;
         Tmp : String (1 .. 20);
      begin
         loop
            I := I - 1;
            Tmp (I) := Character'Val (48 + T mod 10);
            T := T / 10;
            exit when T = 0;
         end loop;
         Buf (N + 1 .. N + 21 - I) := Tmp (I .. 20);
         N := N + 22 - I;
         Buf (N) := ' ';
      end Add;
   begin
      Add (Result'Pos (R.Status)); Add (R.Epoch); Add (R.Pending); Add (R.Ms);
      for C of R.Ref loop
         exit when C = Character'Val (0);
         N := N + 1; Buf (N) := C;
      end loop;
      N := N + 1; Buf (N) := Character'Val (10);
      return (if Write (1, Buf, Word (N)) = Word (N) then 0 else 1);
   end Report;

   function Main (Count : Integer; Args : access Arguments) return Integer is
      DB : Address := System.Null_Address;
      Q : Request := (Submit, Empty, Owner, Empty, 1, 0, Committed);
      R : Reply;
      Setup_Only : Boolean := False;
      Forward : Integer := Count;
      Flags : Integer := 6;
      Old_Mask, Code : Integer;
   begin
      if Count < 4 then return Legacy (Count, Args); end if;
      if Is_Arg (Args (1), "fund") and then
        (Count = 6 or else (Count in 7 .. 9 and then Is_Arg (Args (6), "--receipt"))) then
         Q.Ms := Number (Args (4)); Q.Ref := Label (Args (5));
         if Count >= 8 then Q.Epoch := Number (Args (7)); end if;
         if Count = 9 then Q.Actor := Label (Args (8)); Forward := 8; end if;
      elsif Is_Arg (Args (1), "ack") and Count = 9 then
         Q.Op := Acknowledge;
         Q.Ms := Number (Args (4)); Q.Ref := Label (Args (5)); Q.Epoch := Number (Args (6));
         Q.Actor := Label (Args (7)); Q.Expected := Number (Args (8));
      elsif Is_Arg (Args (1), "track") and Count = 8 then
         Q.Op := Track;
         Q.Ms := Number (Args (4)); Q.Ref := Label (Args (5)); Q.Epoch := Number (Args (6));
         Q.Actor := Label (Args (7));
      elsif Is_Arg (Args (1), "unacked") and Count = 5 then
         Q.Op := Inspect; Q.Actor := Label (Args (4));
      elsif Is_Arg (Args (1), "receipt-status") and Count = 5 then
         Q.Op := Summary; Q.Epoch := Number (Args (4));
      elsif Is_Arg (Args (1), "forget-receipts") and Count = 5 then
         Q.Op := Forget; Q.Epoch := Number (Args (4)); Flags := 2;
      elsif Is_Arg (Args (1), "compact") or else Is_Arg (Args (1), "display") then
         Setup_Only := True;
      else
         return Legacy (Count, Args);
      end if;
      Old_Mask := Umask (8#077#);
      Code := Open (Args (2), DB, Flags, System.Null_Address);
      if Code /= 0 or else
        Timeout (DB, 3000) /= 0 or else not Install (DB, False) then return 1; end if;
      if not Setup_Only then
         Q.Payer := Label (Args (3));
         Run (DB, Q, R);
         if R.Status = Failed then return 1; end if;
      end if;
      if Close (DB) /= 0 then return 1; end if;
      if Setup_Only or else (Q.Op = Submit and R.Status in Registered | Proceed | Closed)
        or else (Q.Op = Forget and R.Status = Proceed) then
         return Legacy (Forward, Args);
      end if;
      if Q.Op = Submit and Count < 7 then return 1; end if;
      return Report (R);
   end Main;
end Receipt_Host;
