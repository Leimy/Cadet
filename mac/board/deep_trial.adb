with Pages; use Pages;
with Desktop_Ports; use Desktop_Ports;
with Services; use Services;
with Buffer_Window; use Buffer_Window;
with Page_Spaces; use Page_Spaces;
with Page_Trees; use Page_Trees;
with Vsock;

--  All policy, measurement and validation run at EL0.
procedure Deep_Trial (Role, Hz, CPUs, Grant, Period : Word) with SPARK_Mode is
   Limit : constant Word := Hz * 3;
   X : constant Key := 251;
   Samples : constant Word := 128;
   Depth : constant Word := 4096;
   function Pattern (I : Index) return Word is (37 + I * 65537);

   procedure Inspect (Which : Word) is
      V, Expected : Word;
   begin
      for K in Key loop
         for J in Offset loop
            Expected := Pattern (Address (K, J));
            if K = X then
               if Which = 11 then Expected := 9 + J;
               elsif Which = 7 and J < 4 then Expected := 9 + J;
               elsif Which = 8 and J < 2 then Expected := 9 + J;
               elsif Which = 9 and J < 2 then Expected := Depth * 2 + J;
               elsif Which = 10 and J in 2 .. 3 then Expected := 9 + J;
               end if;
            end if;
            V := Read (K, J);
            Require (V = Expected);
         end loop;
      end loop;
   end Inspect;

   type Timings is record
      Create, Mount, Turn, Reap : Word;
   end record;
   Zero : constant Timings := (0, 0, 0, 0);

   procedure Drive is
      Root, A, B, M, Temp : Handle;
      R : Report;
      Author, First, Id, Start, Stop, Saved, Gap, Rent, Trip : Word;
      Early, Late, Total, Copy_Time, Warm : Word := 0;
      Plain, Mixed, Auto, Retain : Timings := Zero;
      OK : Boolean;

      procedure New_Actor (N : Word; Actor : out Word) is
         Reply : Report;
      begin
         Control (1, N, 0, 0, Limit, Reply);
         Require (Reply.Status = 0);
         Actor := Reply.Value;
      end New_Actor;

      procedure Close (H : Handle) is
         Done : Boolean;
      begin
         Drop (H, Done);
         Require (Done);
      end Close;

      procedure Reap (H : Handle; Writer : Boolean) is
         Code : Word;
         Done : Boolean;
      begin
         Finish (H, Code, Done);
         Require (Code = 0 and Done = Writer);
      end Reap;

      procedure Child (Source : Handle; N : Word; H : out Handle) is
         Actor : Word;
      begin
         New_Actor (N, Actor);
         Fork (Source, Actor, X, H);
         Require (Live (H));
         Call (4, Actor, Limit);
         Reap (H, True);
      end Child;

      procedure Join (Base, Left, Right : Handle; H : out Handle) is
         Code : Outcome;
         Where : Offset;
      begin
         Merge (Base, Left, Right, Limit, H, Code, Where);
         Require (Code = Joined and Where = 0 and Parent (H) = Revision (Left)
                  and Second_Parent (H) = Revision (Right));
      end Join;

      procedure Check (Source : Handle; N : Word) is
         Actor : Word;
         Lease : Handle;
      begin
         New_Actor (N, Actor);
         Share (Source, Actor, Lease);
         Require (Live (Lease));
         Call (4, Actor, Limit);
         Reap (Lease, False);
      end Check;

      --  Each intermediate result has two physical sources. Both remain
      --  readable after the issuer privately prepares a four-way join.
      procedure Fan_In is
         L, Right, P, Q, Joined_View : Handle;
         Code : Outcome;
         Where : Offset;
      begin
         Child (Root, 20, L);
         Child (Root, 21, Right);
         Join (Root, L, Right, P);
         Close (L);
         Close (Right);
         Child (Root, 22, L);
         Child (Root, 23, Right);
         Join (Root, L, Right, Q);
         Close (L);
         Close (Right);
         Require (Available = 4);
         Child (Root, 24, L);
         Merge (Root, P, L, Limit, Joined_View, Code, Where);
         Require (Code = Conflict and Where = 1 and Joined_View = Empty and Available = 3);
         Close (L);
         Join (Root, P, Q, Joined_View);
         Require (Available = 2);
         Check (P, 8);
         Check (Q, 10);
         Close (P);
         Close (Q);
         Require (Available = 6);
         Check (Joined_View, 7);
         Close (Joined_View);
         Require (Available = 8);
      end Fan_In;

      --  A second shape. Repeatedly merge a previously joined tip with
      --  another original-root fork, one new word at a time.
      procedure Fold is
         Tip, Leaf, New_Tip : Handle;
      begin
         Child (Root, 10_000, Tip);
         for J in Word range 1 .. Offset'Last loop
            Child (Root, 10_000 + J, Leaf);
            Join (Root, Tip, Leaf, New_Tip);
            Close (Leaf);
            Close (Tip);
            Tip := New_Tip;
            Require (Available = 6);
         end loop;
         Check (Tip, 11);
         Close (Tip);
         Require (Available = 8);
      end Fold;

      procedure Chain is
         Base, Left, Right, Next : Handle;
         T, Elapsed : Word;
      begin
         Base := Root;
         for I in Word range 1 .. Depth loop
            T := Stamp;
            Child (Base, 100 + 2 * I, Left);
            Child (Base, 101 + 2 * I, Right);
            Join (Base, Left, Right, Next);
            Close (Left);
            Close (Right);
            if I > 1 then Close (Base); end if;
            Base := Next;
            Elapsed := Stamp;
            Elapsed := Elapsed - T;
            Total := Total + Elapsed;
            if I <= Samples then Early := Early + Elapsed; end if;
            if I > Depth - Samples then Late := Late + Elapsed; end if;
            Require (Available = 6);
         end loop;
         Check (Base, 9);
         Close (Base);
         Require (Available = 8);
      end Chain;

      procedure One (Source : Handle; Stats : in out Timings) is
         Actor, T, U : Word;
         Lease : Handle;
      begin
         T := Stamp;
         New_Actor (2, Actor);
         U := Stamp;
         Stats.Create := Stats.Create + U - T;
         T := Stamp;
         Share (Source, Actor, Lease);
         U := Stamp;
         Stats.Mount := Stats.Mount + U - T;
         Require (Live (Lease));
         T := Stamp;
         Call (4, Actor, Limit);
         U := Stamp;
         Stats.Turn := Stats.Turn + U - T;
         T := Stamp;
         Reap (Lease, False);
         U := Stamp;
         Stats.Reap := Stats.Reap + U - T;
      end One;

      procedure Resume (Actor : Word) is
         Reply : Report;
      begin
         Control (4, Actor, Limit, 0, 0, Reply);
         Require (Reply.Status = 6);
      end Resume;

      procedure Send (T : Timings) is
      begin
         Vsock.Transmit (T.Create, 0);
         Vsock.Transmit (T.Mount, 0);
         Vsock.Transmit (T.Turn, 0);
         Vsock.Transmit (T.Reap, 0);
      end Send;

   begin
      Require (CPUs in 4 .. 10 and Grant = Period);
      Vsock.Init;
      New_Actor (1, Author);
      New_Actor (20, First);
      Call (24, Author, First, 1);
      Call (4, Author, Limit);
      Control (5, Author, 0, 0, 0, R);
      Require (R.Status = 0 and R.Value = 2);
      Open (R.Value, Root);
      Price (0, 0);
      Fork (Root, First, X, A);
      Call (4, First, Limit);
      Reap (A, True);
      Close (A);
      Fan_In;
      Fold;
      Chain;

      Child (Root, 20, A);
      Child (Root, 21, B);
      --  Paired calibration. The ratio uses aggregate ticks so a short
      --  operation need not be rounded to a whole counter tick.
      for I in Word range 1 .. Samples loop
         Join (Root, A, B, M);
         One (M, Mixed);
         Start := Stamp;
         Compact (M, X, OK);
         Stop := Stamp;
         Copy_Time := Copy_Time + Stop - Start;
         Require (OK and Alternate (M, X) = 0);
         One (M, Plain);
         Close (M);
      end loop;
      Gap := (if Mixed.Mount > Plain.Mount then Mixed.Mount - Plain.Mount else 0);
      Rent := Break_Even (Copy_Time, Gap);
      Join (Root, A, B, M);
      for I in Word range 1 .. Samples loop One (M, Retain); end loop;
      Require (Alternate (M, X) /= 0);
      Price (Copy_Time, Gap);
      Trip := 0;
      for I in Word range 1 .. Samples loop
         One (M, Auto);
         if Trip = 0 and Alternate (M, X) = 0 then Trip := I; end if;
      end loop;
      Require (Trip = (if Rent in 1 .. Samples - 1 then Rent + 1 else 0));
      Check (M, 8);

      --  Same two reads and checks per request. Reuse the existing actor,
      --  including its mapping and CPU grant, until the final collect.
      New_Actor (3, Id);
      Share (M, Id, Temp);
      Require (Live (Temp));
      Start := Stamp;
      for I in Word range 1 .. Samples loop Resume (Id); end loop;
      Stop := Stamp;
      Warm := Stop - Start;
      Call (4, Id, Limit);
      Reap (Temp, False);
      Close (M);

      --  Hold both physical inputs through a suspended lease, then fill
      --  the pool. A missed compaction must never deny a read.
      Price (1, 1);
      Join (Root, A, B, M);
      Close (A);
      Close (B);
      Saved := Revision (M);
      New_Actor (4, Id);
      Share (M, Id, Temp);
      Require (Live (Temp) and Alternate (M, X) /= 0);
      Resume (Id);
      declare
         Fill : array (1 .. 3) of Handle;
         Code : Outcome;
         Where : Offset;
         Denied : Handle;
      begin
         for I in Fill'Range loop
            Child (Root, 20, A);
            Child (Root, 21, B);
            Join (Root, A, B, Fill (I));
            Close (A);
            Close (B);
         end loop;
         Require (Available = 0);
         Merge (Root, M, Fill (1), Limit, Denied, Code, Where);
         Require (Code = Full and Denied = Empty and Where = 0);
         Check (M, 8);
         Require (Available = 0 and Alternate (M, X) /= 0);
         for H of Fill loop Close (H); end loop;
      end;
      Check (M, 8);
      Require (Revision (M) = Saved and Alternate (M, X) = 0 and Available = 5);
      Close (M);
      Compact (M, X, OK);
      Require (not OK and Available = 6);
      Call (4, Id, Limit);
      Reap (Temp, False);
      Require (Available = 8);
      Check (Root, 5);
      Close (Root);

      Vsock.Transmit (1, 0);
      Vsock.Transmit (23, 0);
      Vsock.Transmit (CPUs, 0);
      Vsock.Transmit (Hz, 0);
      Vsock.Transmit (Samples, 0);
      Vsock.Transmit (Depth, 0);
      Vsock.Transmit (Early, 0);
      Vsock.Transmit (Late, 0);
      Vsock.Transmit (Total, 0);
      Vsock.Transmit (Copy_Time, 0);
      Vsock.Transmit (Rent, 0);
      Vsock.Transmit (Trip, 0);
      Vsock.Transmit (Retain.Mount, 0);
      Vsock.Transmit (Auto.Mount, 0);
      Vsock.Transmit (Warm, 0);
      Send (Mixed);
      Send (Plain);
      Vsock.Transmit (Word (Available), 0);
      Vsock.Transmit (Saved, 1);
      for J in 0 .. 15 loop
         Start := Vsock.Octet;
         Require (Start = Boolean'Pos (J = 0));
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
      when 2 | 3 =>
         for I in Word range 1 .. (if Role = 2 then 1 else Samples) loop
            V := Read (X, 0);
            Require (V = 9);
            V := Read (X, 1);
            Require (V = 10);
            if Role = 3 then Pause_Turn; end if;
         end loop;
      when 4 => Inspect (8); Pause_Turn; Inspect (8);
      when 5 | 7 .. 11 => Inspect (Role);
      when 20 .. 23 => Edit (X, Role - 20, Role - 11);
      when 24 => Edit (X, 1, 99);
      when 10_000 .. 10_511 => Edit (X, Role - 10_000, Role - 10_000 + 9);
      when 102 .. 101 + 2 * Depth => Edit (X, Role mod 2, Role - 100);
      when others => Fail;
   end case;
   Call (2, Commit);
end Deep_Trial;
