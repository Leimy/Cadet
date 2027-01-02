with Pages; use Pages;
with Desktop_Ports; use Desktop_Ports;
with Services; use Services;
with Buffer_Window; use Buffer_Window;
with Page_Spaces; use Page_Spaces;
with Vsock;

procedure Revision_Trial (Role, Hz, CPUs, Grant, Period : Word) with SPARK_Mode is
   Limit : constant Word := Hz * 3; -- ten actors share init's 60 s
   --  Private result pages and a read-only start gate, never buffer data.
   Result : constant Word := Shared;
   Start : constant Word := Shared + 4096;
   function Box_Of (N : Word) return Word is (Shared + N * 4096);
   function Pattern (I : Index) return Word is (I * 65537 + 37);
   procedure Await (Addr, Expected : Word) is
      V : Word;
   begin
      loop
         V := Load (Addr);
         exit when V = Expected;
      end loop;
   end Await;
   procedure Verify_Parent is
      V : Word;
   begin
      for I in Index loop
         V := Data (I);
         if V /= Pattern (I) then Fail; end if;
      end loop;
   end Verify_Parent;

   procedure Produce is
      A, B, V : Word;
      R : Report;
   begin
      V := Core;
      Require (V = CPUs - 1);
      for I in Index loop Data (I) := Pattern (I); end loop;
      Store (Result, 1);
      Pause_Turn;
      V := Core;
      Require (V = 0);
      Control (27, 0, 0, 0, 0, R);
      Require (R.Status = 1);
      A := Stamp;
      Control (27, 1, 0, 0, 0, R);
      B := Stamp;
      Require (R.Status = 0 and R.Value = 2);
      Store (Result + 8, R.Value);
      Store (Result + 16, B - A);
      Control (25, 2, 0, 0, 0, R);
      Require (R.Status = 1);
      Control (27, 2, 0, 0, 0, R);
      Require (R.Status = 1);
      Pause_Turn;
      V := Core;
      Require (V = CPUs - 1);
      Verify_Parent;
      Store (Result + 24, V);
      Data (0) := 0; -- the original writer must fault on its old CPU
      Call (2, 0);
   end Produce;

   procedure Edit (Sealed : Word) is
      A, B, V, Stale : Word;
      OK : Boolean;
      Chosen : constant Key := 251;
   begin
      A := Stamp;
      for N in 1 .. 4096 loop
         Fork (Sealed, OK);
         Require (OK);
      end loop;
      B := Stamp;
      Store (Result + 16, B - A);
      --  One fresh branch per page, covering both boundaries.
      A := Stamp;
      for K in Key loop
         Fork (Sealed, OK);
         Require (OK);
         Put (Head, K, 0, 17, OK);
         Require (OK and Dirty = 1);
      end loop;
      B := Stamp;
      Store (Result + 24, B - A);
      Stale := Head;
      Fork (Sealed, OK);
      Require (OK and Dirty = 0 and Base = Sealed);
      Put (Stale, Chosen, 0, 41, OK);
      Require (not OK and Dirty = 0);
      Stale := Head;
      Put (Stale, Chosen, 0, 42, OK);
      Require (OK and Dirty = 1);
      Put (Stale, Chosen, 0, 41, OK);
      Require (not OK and Head = Stale + 1);
      A := Stamp;
      for N in Word range 1 .. 4096 loop
         Put (Head, Chosen, Offset'Last, N, OK);
         Require (OK);
      end loop;
      B := Stamp;
      Store (Result + 32, B - A);
      Require (Dirty = 1 and Base = Sealed and Head = Stale + 4097);
      for K in Key loop
         for J in Offset loop
            V := Get (K, J);
            if V /= (if K = Chosen and J = 0 then 42
                     elsif K = Chosen and J = Offset'Last then 4096
                     else Pattern (Address (K, J))) then Fail; end if;
         end loop;
      end loop;
      Store (Result + 40, Word (Dirty));
      Store (Result + 48, Head);
   end Edit;

   procedure Reader is
      V, A, B : Word;
      R : Report;
   begin
      V := Core;
      Require (V = Role - 1);
      Control (28, 1, 2, 0, 0, R);
      Require (R.Status = 1);
      Store (Result, 1);
      Await (Start, 1);
      A := Stamp;
      Verify_Parent;
      B := Stamp;
      Store (Result + 8, B - A);
      if Role = 2 then
         V := Load (Start + 8);
         Edit (V);
      end if;
      Store (Result, 2);
      Await (Start, 2);
      Verify_Parent;
      Store (Result, 3);
      if Role = 3 then Data (Index'Last) := 0; end if;
      Call (2, 0);
   end Reader;

   procedure Drive is
      Count : constant Word := Load (16#4010_3000#);
      subtype Reader_Id is Word range 2 .. 10;
      Ids : array (Reader_Id) of Word := (others => 0);
      R : Report;
      Author, Probe, Version, A, B, Share, Elapsed, Slowest, V : Word;
      procedure Create (N : Word; Id : out Word) is
      begin
         Control (1, N, 0, 0, Limit, R);
         Require (R.Status = 0);
         Id := R.Value;
         Call (9, Id, N, Result, 1);
         Call (9, Id, 0, Start, 0);
      end Create;
      procedure Collect (Id, Status : Word) is
      begin
         loop
            Control (5, Id, 0, 0, 0, R);
            exit when R.Status /= 7;
         end loop;
         Require (R.Status = Status);
      end Collect;
   begin
      if Count not in 2 .. 9 or CPUs <= Count or Grant /= Period then Fail; end if;
      Vsock.Init;
      Create (1, Author);
      for N in Word range 2 .. Count + 1 loop Create (N, Ids (N)); end loop;
      Call (24, Author, Ids (2), 1);
      Control (28, Ids (2), 1, 0, 0, R);
      Require (R.Status = 1);
      Call (7, Author, CPUs - 1, Limit);
      Await (Box_Of (1), 1);
      loop
         Control (4, Author, Limit, 0, 0, R);
         exit when R.Status /= 7;
      end loop;
      Require (R.Status = Paused);
      Version := Load (Box_Of (1) + 8);
      Require (Version = 2);
      Store (Shared + 8, Version);
      Control (28, Ids (2), Version - 1, 0, 0, R);
      Require (R.Status = 1);
      A := Stamp;
      for N in Word range 2 .. Count + 1 loop
         Call (28, Ids (N), Version);
      end loop;
      B := Stamp;
      Share := B - A;
      Control (28, Ids (2), Version, 0, 0, R);
      Require (R.Status = 1);
      Call (7, Author, CPUs - 1, Limit);
      Collect (Author, 5);
      V := Load (Box_Of (1) + 24);
      Require (V = CPUs - 1);
      --  The vacated slot alone conveys no access.
      Create (11, Probe);
      Control (4, Probe, Limit, 0, 0, R);
      Require (R.Status = 5);
      Collect (Probe, 5);
      V := Load (Box_Of (11));
      Require (V = 1);
      for N in Word range 2 .. Count + 1 loop
         Call (7, Ids (N), N - 1, Limit);
      end loop;
      for N in Word range 2 .. Count + 1 loop Await (Box_Of (N), 1); end loop;
      A := Stamp;
      Store (Shared, 1);
      for N in Word range 2 .. Count + 1 loop Await (Box_Of (N), 2); end loop;
      B := Stamp;
      Elapsed := B - A;
      Store (Shared, 2);
      Slowest := 0;
      for N in Word range 2 .. Count + 1 loop
         Collect (Ids (N), (if N = 3 then 5 else 0));
         V := Load (Box_Of (N));
         Require (V = 3);
         V := Load (Box_Of (N) + 8);
         Slowest := Word'Max (V, Slowest);
      end loop;
      --  A late reader still sees the sealed bytes after everyone exits.
      Create (12, Probe);
      Call (28, Probe, Version);
      Call (4, Probe, Limit);
      Collect (Probe, 0);
      Vsock.Transmit (1, 0);
      Vsock.Transmit (12, 0);
      Vsock.Transmit (CPUs, 0);
      Vsock.Transmit (Hz, 0);
      Vsock.Transmit (Count, 0);
      Vsock.Transmit (Version, 0);
      V := Load (Box_Of (1) + 16);
      Vsock.Transmit (V, 0);
      Vsock.Transmit (Share, 0);
      Vsock.Transmit (Slowest, 0);
      Vsock.Transmit (Elapsed, 0);
      for J in Word range 2 .. 5 loop
         V := Load (Box_Of (2) + 8 * J);
         Vsock.Transmit (V, Boolean'Pos (J = 5));
      end loop;
      for J in 0 .. 15 loop
         V := Vsock.Octet;
         Require (V = Boolean'Pos (J = 0));
      end loop;
   end Drive;
   V : Word;
begin
   case Role is
      when 0 => Drive;
      when 1 => Produce;
      when 2 .. 10 => Reader;
      when 11 =>
         Store (Result, 1);
         V := Data (0);
         Store (Result, V);
      when 12 => Verify_Parent;
      when others => Fail;
   end case;
end Revision_Trial;
