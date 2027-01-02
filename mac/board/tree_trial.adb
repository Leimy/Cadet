with Pages; use Pages;
with Desktop_Ports; use Desktop_Ports;
with Services; use Services;
with Buffer_Window; use Buffer_Window;
with Page_Spaces; use Page_Spaces;
with Page_Trees; use Page_Trees;
with Vsock;

--  All directory decisions live in the initial user actor. Each edit runs
--  in a fresh address space, and publication follows the writer's retirement.
procedure Tree_Trial (Role, Hz, CPUs, Grant, Period : Word) with SPARK_Mode is
   Limit : constant Word := Hz * 3;
   Signal : constant Word := Shared + 20 * 4096;
   Iterations : constant := 128;
   X : constant Key := 251;
   Y : constant Key := 17;
   function Pattern (I : Index) return Word is (37 + I * 65537);
   procedure Await (Expected : Word) is
      V : Word;
   begin
      loop
         V := Load (Signal);
         exit when V = Expected;
      end loop;
   end Await;

   --  Independent oracle for all 262,144 words, including unedited offsets
   --  in an inherited page and both siblings' different values of X.
   procedure Check (Which : Word) is
      V, Expected : Word;
   begin
      for K in Key loop
         for J in Offset loop
            Expected := Pattern (Address (K, J));
            if ((Which = 25 and K < 8) or (Which = 37 and K < 6)) and J = 0 then Expected := 100 + K;
            elsif K = X and J = 0 then
               if Which in 8 | 9 | 10 | 12 | 30 .. 34 | 36 | 37 then Expected := 42;
               elsif Which = 11 then Expected := 73;
               end if;
            elsif K = Y and J = 7 and Which in 9 | 10 | 34 | 36 then Expected := 55;
            elsif K = X and J = 1 and Which in 10 | 30 | 33 | 34 | 36 | 37 then Expected := 99;
            elsif K = X and J in 63 | 64 | 511 and Which in 31 | 33 | 34 | 36 then
               Expected := 700 + J;
            elsif K = X and J = 511 and Which = 32 then Expected := 555;
            elsif K = X and J = 2 and Which = 36 then Expected := 888;
            elsif K = Key'Last and J = Offset'Last and Which = 13 then Expected := 77;
            end if;
            V := Read (K, J);
            if V /= Expected then Fail; end if;
         end loop;
      end loop;
   end Check;

   procedure Drive is
      R : Report;
      Root, A, B, C, D, Pin, Temp, Old, Other : Handle;
      Author, Editor, Id, Frame_X, Frame_Y, T, V, Status : Word;
      Bind_Time, Run_Time, Seal_Time, Drop_Time : Word := 0;
      Pages_Time, Words_Time, Conflict_Time : Word := 0;
      Plain_Time, Split_Time : Word;
      OK : Boolean;

      procedure Create (N : Word; Actor : out Word) is
         Reply : Report;
      begin
         Control (1, N, 0, 0, Limit, Reply);
         Require (Reply.Status = 0);
         Actor := Reply.Value;
         if N in 12 | 14 | 15 | 29 then Call (9, Actor, 20, Signal, 1); end if;
      end Create;
      procedure Close (H : Handle) is
         Done : Boolean;
      begin
         Drop (H, Done);
         Require (Done and not Live (H));
      end Close;
      procedure Complete (H : Handle; Code : Word; Publish : Boolean) is
         S : Word;
         Done : Boolean;
      begin
         loop
            Finish (H, S, Done);
            exit when S /= 7;
         end loop;
         Require (S = Code and Done = Publish and Live (H) = Publish);
      end Complete;
      procedure Child (Source : Handle; N : Word; K : Key; H : out Handle) is
         Actor : Word;
         Denied : Handle;
         S : Word;
         Done : Boolean;
      begin
         Create (N, Actor);
         Fork (Source, Actor, K, H);
         Require (Live (H));
         --  An uncommitted draft cannot be read, dropped or sealed early.
         Share (H, 1, Denied);
         Require (Denied = Empty);
         Drop (H, Done);
         Require (not Done);
         Finish (H, S, Done);
         Require (S = 7 and not Done and Live (H));
         Call (4, Actor, Limit);
         Complete (H, 0, True);
         Require (Parent (H) = Revision (Source));
      end Child;
      procedure Inspect (Source : Handle; N : Word) is
         Actor : Word;
         Lease : Handle;
      begin
         Create (N, Actor);
         Share (Source, Actor, Lease);
         Require (Live (Lease));
         Call (4, Actor, Limit);
         Complete (Lease, 0, False);
      end Inspect;
      procedure Time_Reads (Source : Handle; Time : out Word) is
         Actor : Word;
         Lease : Handle;
      begin
         Create (29, Actor);
         Share (Source, Actor, Lease);
         Require (Live (Lease));
         Call (4, Actor, Limit);
         --  The reader reports through the signal page. Finish owns collect.
         Time := Load (Signal);
         Require (Time > 0);
         Complete (Lease, 0, False);
      end Time_Reads;

      procedure Test_Merge is
         Base, L, Rgt, Y_Fork, Clash, M, Lease, Next, Equal : Handle;
         Code : Outcome;
         Where : Offset;
         Actor, Start, Stop, LF, RF : Word;
      begin
         Child (Root, 2, X, Base);
         Child (Root, 2, X, Equal);
         Merge (Root, Base, Equal, Limit, M, Code, Where);
         Require (Code = Joined and Alternate (M, X) = 0);
         Inspect (M, 8);
         Close (M);
         Close (Equal);
         Child (Base, 5, X, L);
         Child (Base, 27, X, Rgt);
         Child (Base, 3, Y, Y_Fork);
         Child (Base, 28, X, Clash);
         LF := Backing (L, X);
         RF := Backing (Rgt, X);
         Require (Available = 3 and LF /= RF);
         Merge (Root, L, Rgt, Limit, M, Code, Where);
         Require (Code = Invalid and M = Empty);
         Merge (Base, L, Rgt, 0, M, Code, Where);
         Require (Code = Unavailable and M = Empty);

         Store (Signal, 0);
         Create (12, Actor);
         Share (Base, Actor, Lease);
         Require (Live (Lease));
         Call (7, Actor, CPUs - 1, Limit);
         Await (1);
         for I in 1 .. Iterations loop
            Start := Stamp;
            Merge (Base, L, Y_Fork, Limit, M, Code, Where);
            Stop := Stamp;
            Pages_Time := Pages_Time + Stop - Start;
            Require (Code = Joined and Parent (M) = Revision (L)
                     and Second_Parent (M) = Revision (Y_Fork)
                     and Backing (M, X) = LF and Backing (M, Y) = Backing (Y_Fork, Y)
                     and Available = 3);
            Close (M);

            Start := Stamp;
            Merge (Base, L, Rgt, Limit, M, Code, Where);
            Stop := Stamp;
            Words_Time := Words_Time + Stop - Start;
            Require (Code = Joined and Backing (M, X) = LF and Alternate (M, X) = RF
                     and Available = 3);
            Close (M);

            Start := Stamp;
            Merge (Base, Rgt, Clash, Limit, M, Code, Where);
            Stop := Stamp;
            Conflict_Time := Conflict_Time + Stop - Start;
            Require (Code = Conflict and Where = Offset'Last and M = Empty and Available = 3);
         end loop;
         Store (Signal, 2);
         Complete (Lease, 0, False);
         Inspect (Base, 8);
         Inspect (L, 30);
         Inspect (Rgt, 31);
         Inspect (Y_Fork, 9);
         Inspect (Clash, 32);
         Merge (Base, Y_Fork, L, Limit, M, Code, Where);
         Require (Code = Joined);
         Inspect (M, 10);
         Close (M);
         Close (Y_Fork);
         Close (Clash);
         Merge (Base, Rgt, L, Limit, M, Code, Where);
         Require (Code = Joined and Alternate (M, X) = LF);
         Inspect (M, 33);
         Time_Reads (L, Plain_Time);
         Time_Reads (M, Split_Time);
         Close (Base);
         Close (L);
         Close (Rgt);
         Require (Readers (LF) = 1 and Readers (RF) = 1 and Available = 6);
         Merge (Base, L, Rgt, Limit, Next, Code, Where);
         Require (Code = Invalid and Next = Empty);
         --  A fork can inherit a mixed page or replace it with one private page.
         Child (M, 3, Y, Next);
         Close (M);
         Inspect (Next, 34);
         Child (Next, 35, X, M);
         Inspect (Next, 34);
         Close (Next);
         Require (Readers (LF) = 0 and Readers (RF) = 0 and Available = 6);
         Inspect (M, 36);
         Close (M);
         Require (Available = 8);

         --  No spare data page exists, even temporarily, for this merge.
         Base := Root;
         for J in Word range 0 .. 5 loop
            Child (Base, 17 + J, J, Next);
            if J /= 0 then Close (Base); end if;
            Base := Next;
         end loop;
         Child (Base, 2, X, L);
         Child (Base, 5, X, Rgt);
         Require (Available = 0);
         Merge (Base, L, Rgt, Limit, M, Code, Where);
         Require (Code = Joined and Available = 0);
         Close (L);
         Close (Rgt);
         Close (Base);
         Require (Available = 0);
         Inspect (M, 37);
         Close (M);
         Require (Available = 8);
      end Test_Merge;

   begin
      Require (CPUs in 4 .. 10 and Grant = Period);
      Vsock.Init;
      Create (1, Author);
      Create (2, Editor);
      Call (24, Author, Editor, 1);
      Call (4, Author, Limit);
      Control (5, Author, 0, 0, 0, R);
      Require (R.Status = 0 and R.Value = 2);
      Open (R.Value, Root);
      Require (Live (Root) and Available = 8);

      --  Root -> A(X) -> B(X,Y) -> D(X',Y). C(X'') starts at Root.
      Fork (Root, Editor, X, A);
      Require (Live (A));
      Call (7, Editor, CPUs - 1, Limit);
      Complete (A, 0, True);
      Frame_X := Backing (A, X);
      Child (A, 3, Y, B);
      Child (Root, 4, X, C);
      Child (B, 5, X, D);
      Frame_Y := Backing (B, Y);
      Require (Frame_X /= 0 and Frame_Y /= 0 and Frame_X = Backing (B, X)
               and Frame_Y = Backing (D, Y) and Backing (D, X) /= Frame_X
               and Backing (C, X) /= Frame_X and Available = 4);
      Inspect (A, 8);
      Inspect (B, 9);
      Inspect (D, 10);
      Inspect (C, 11);

      --  A reader faults on an inherited page. Its alias retires on collect.
      Store (Signal, 0);
      Create (14, Id);
      Share (B, Id, Temp);
      Call (7, Id, CPUs - 1, Limit);
      Complete (Temp, 5, False);
      V := Load (Signal);
      Require (V = 14);
      Inspect (B, 9);

      --  A failed editor has partly filled a page. Its data cannot publish.
      Store (Signal, 0);
      Create (15, Id);
      Fork (B, Id, 0, Temp);
      Require (Live (Temp) and Available = 3);
      Call (7, Id, CPUs - 1, Limit);
      Complete (Temp, 5, False);
      V := Load (Signal);
      Require (V = 15 and Available = 4);
      Inspect (B, 9);

      --  Keep A live solely through a mapping on another CPU. B can die
      --  independently, and D still needs Y but has shadowed X.
      Store (Signal, 0);
      Create (12, Id);
      Share (A, Id, Pin);
      Require (Readers (Frame_X) = 3);
      Call (7, Id, CPUs - 1, Limit);
      Await (1);
      Close (A);
      Close (B);
      Require (Readers (Frame_X) = 1 and Readers (Frame_Y) = 1 and Available = 4);
      Drop (Pin, OK);
      Require (not OK);
      Finish (Pin, Status, OK);
      Require (Status = 7 and not OK);
      Child (Root, 7, Key'Last, Other);
      Require (Backing (Other, Key'Last) /= Frame_X);
      Close (Other);
      Store (Signal, 2);
      Complete (Pin, 0, False);
      Require (Readers (Frame_X) = 0 and Available = 5);

      --  Now reuse both the first slot and its frame. The new editor checks
      --  every scratch word is zero before making the next private copy.
      Child (Root, 7, Key'Last, Temp);
      Require (Backing (Temp, Key'Last) = Frame_X and Available = 4);
      Drop (A, OK);
      Require (not OK and Live (Temp));
      Finish (Pin, Status, OK);
      Require (Status = 1 and not OK and Live (Temp));
      Share (A, 1, Old);
      Require (Old = Empty);
      Inspect (Temp, 13);
      Inspect (D, 10);
      Inspect (C, 11);
      Close (Temp);
      Close (D);
      Close (C);
      Require (Available = 8);

      --  Walk deeper than the spare directory capacity by dropping parents.
      --  All eight data pages must survive. Deny a ninth editor without
      --  consuming its actor, then admit it after releasing the leaf.
      Old := Root;
      for I in Word range 0 .. 7 loop
         Child (Old, 17 + I, I, Temp);
         if I /= 0 then Close (Old); end if;
         Old := Temp;
      end loop;
      Require (Available = 0);
      Create (26, Id);
      Fork (Old, Id, X, Temp);
      Require (Temp = Empty);
      Inspect (Old, 25);
      Close (Old);
      Require (Available = 8);
      Fork (Root, Id, X, Temp);
      Require (Live (Temp));
      Call (4, Id, Limit);
      Complete (Temp, 0, False);
      Require (Available = 8);

      Test_Merge;

      --  Time actual grants, edit turns, collection and capability drops.
      --  Actor creation is outside the measurement. Never reuse a stale ID.
      for I in 1 .. Iterations loop
         Create (2, Id);
         T := Stamp;
         Fork (Root, Id, X, Temp);
         V := Stamp;
         Bind_Time := Bind_Time + V - T;
         Require (Live (Temp));
         T := Stamp;
         Call (4, Id, Limit);
         V := Stamp;
         Run_Time := Run_Time + V - T;
         T := Stamp;
         Complete (Temp, 0, True);
         V := Stamp;
         Seal_Time := Seal_Time + V - T;
         T := Stamp;
         Close (Temp);
         V := Stamp;
         Drop_Time := Drop_Time + V - T;
      end loop;
      Inspect (Root, 16);
      Close (Root);
      Require (Available = 8);
      Vsock.Transmit (1, 0);
      Vsock.Transmit (13, 0);
      Vsock.Transmit (CPUs, 0);
      Vsock.Transmit (Hz, 0);
      Vsock.Transmit (Iterations, 0);
      Vsock.Transmit (Bind_Time, 0);
      Vsock.Transmit (Run_Time, 0);
      Vsock.Transmit (Seal_Time, 0);
      Vsock.Transmit (Drop_Time, 0);
      Vsock.Transmit (Pages_Time, 0);
      Vsock.Transmit (Words_Time, 0);
      Vsock.Transmit (Conflict_Time, 0);
      Vsock.Transmit (Plain_Time, 0);
      Vsock.Transmit (Split_Time, 0);
      Vsock.Transmit (Word (Available), 1);
      for J in 0 .. 15 loop
         V := Vsock.Octet;
         Require (V = Boolean'Pos (J = 0));
      end loop;
   end Drive;

   V : Word;
   R : Report;
begin
   case Role is
      when 0 => Drive; return;
      when Resolver_Role => Resolve;
      when 1 =>
         for I in Index loop Data (I) := Pattern (I); end loop;
         Control (27, 1, 0, 0, 0, R);
         Require (R.Status = 0);
         Call (2, R.Value);
      when 2 => Edit (X, 0, 42);
      when 3 => Edit (Y, 7, 55);
      when 4 => Edit (X, 0, 73);
      when 5 => Edit (X, 1, 99);
      when 7 =>
         for J in Offset loop
            V := Load (Output + J * 8);
            Require (V = 0);
         end loop;
         Edit (Key'Last, Offset'Last, 77);
      when 12 =>
         Check (12);
         Store (Signal, 1);
         Await (2);
         Check (12);
      when 14 =>
         V := Load (Shared + X / 2 * 8);
         V := V / 2 ** 32;
         Require (V /= 0);
         Store (Signal, 14);
         Store (V, 999);
      when 15 =>
         Store (Output, 777);
         Store (Signal, 15);
         Fail;
      when 17 .. 24 => Edit (Role - 17, 0, 100 + (Role - 17));
      when 26 => Edit (X, 0, 999); Call (2, 0);
      when 27 =>
         Edit (X, 63, 763);
         Store (Output + 64 * 8, 764);
         Store (Output + 511 * 8, 1211);
      when 28 => Edit (X, 511, 555);
      when 29 =>
         declare
            Start, Stop, Sum : Word := 0;
         begin
            Start := Stamp;
            for I in 1 .. Iterations loop
               for J in Offset loop
                  V := Read (X, J);
                  Sum := Sum + V;
               end loop;
            end loop;
            Stop := Stamp;
            Require (Sum /= 0);
            Store (Signal, Stop - Start);
         end;
      when 35 => Edit (X, 2, 888);
      when 8 .. 11 | 13 | 16 | 25 | 30 .. 34 | 36 | 37 => Check (Role);
      when others => Fail;
   end case;
   Call (2, Commit);
end Tree_Trial;
