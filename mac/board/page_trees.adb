with Desktop_Ports; use Desktop_Ports;
with Services; use Services;
with Buffer_Window; use Buffer_Window;

package body Page_Trees with SPARK_Mode is
   --  Pages 0..7 hold private read-only directories, 8..15 hold data.
   --  A flattened directory retains only visible pages. Parent is provenance.
   subtype Frame is Word range 8 .. 15;
   Absent : constant := 512;
   subtype Label is Word range 0 .. Absent;
   type View is array (Frame) of Label;
   subtype Chunk is Word range 0 .. 7;
   type Bitmap is array (Chunk) of Word;
   type Split is record
      Other : Word;
      Bits : Bitmap;
   end record;
   Plain : constant Split := (0, (others => 0));
   type Selections is array (Frame) of Split;
   type Kind is (Vacant, Sealed, Reading, Writing);
   type Node is record
      State : Kind;
      Generation, Origin, Actor : Word;
      Entries : View;
      Scratch : Word;
      Changed : Key;
      Partner, Basis : Word;
      Picks : Selections;
   end record;
   function Clear return Node is
     ((Vacant, 0, 0, 0, (others => Absent), 0, 0, 0, 0, (others => Plain)));
   type Directory is array (Slot) of Node;
   Table : Directory := (others => Clear);
   Last, Block : Word := 0;
   --  Meter accesses by revision, never by a reusable slot alone.
   type Meter is record
      ID, Count : Word;
   end record;
   Hot : array (Slot, Frame) of Meter := (others => (others => (0, 0)));
   Threshold : Word := 0;

   function Live (H : Handle) return Boolean is
     (H.Generation /= 0 and Table (H.Place).Generation = H.Generation);
   function Revision (H : Handle) return Word is (if Live (H) then H.Generation else 0);
   function Parent (H : Handle) return Word is
     (if Live (H) then Table (H.Place).Origin else 0);
   function Second_Parent (H : Handle) return Word is
     (if Live (H) then Table (H.Place).Partner else 0);
   function Alternate (H : Handle; K : Key) return Word is
      F : constant Word := Backing (H, K);
   begin
      return (if F in Frame then Table (H.Place).Picks (F).Other else 0);
   end Alternate;
   function Backing (H : Handle; K : Key) return Word is
   begin
      if Live (H) then
         for F in Frame loop
            if Table (H.Place).Entries (F) = K then return F; end if;
         end loop;
      end if;
      return 0;
   end Backing;

   function Holds (N : Node; F : Frame) return Boolean is
     (N.Entries (F) /= Absent or N.Scratch = F or
      (for some P of N.Picks => P.Other = F));

   function Readers (Frame : Word) return Natural is
      N : Natural := 0;
   begin
      if Frame not in Page_Trees.Frame then return 0; end if;
      for I in Slot loop
         pragma Loop_Invariant (N < I);
         if Holds (Table (I), Frame) then N := N + 1; end if;
      end loop;
      return N;
   end Readers;

   function Spare (Avoid : Word := 0) return Word
     with Post => Spare'Result = 0 or else
       (Spare'Result in Frame and then Spare'Result /= Avoid and then
        (for all S in Slot => not Holds (Table (S), Spare'Result)))
   is
   begin
      for F in Frame loop
         if F /= Avoid and then (for all S in Slot => not Holds (Table (S), F)) then return F; end if;
      end loop;
      return 0;
   end Spare;

   function Available return Natural is
      N : Natural := 0;
   begin
      for F in Frame loop
         pragma Loop_Invariant (N <= Natural (F - Frame'First));
         if Readers (F) = 0 then N := N + 1; end if;
      end loop;
      return N;
   end Available;

   procedure Open (Version : Word; Root : out Handle) is
   begin
      Root := Empty;
      if Last /= 0 or Version = 0 then return; end if;
      --  The freestanding actor entry has no Ada binder elaboration pass.
      Table := (others => Clear);
      --  Pilot M5 estimates in ns. A caller can supply local calibration.
      Price (1024, 140);
      Last := Version;
      Block := Version;
      Root := (1, Last);
      Table (1).Generation := Last;
      Table (1).State := Sealed;
   end Open;

   --  One private manifest per mapping. Two 32-bit VAs per word leave
   --  the upper 2 KiB for alternate addresses and 512-bit selectors.
   function Alias (F : Word) return Word is (Shared + (F - 7) * 4096);
   function Row (K : Key) return Word is (K / 2 * 8);
   function Scale (K : Key) return Word is (if K mod 2 = 0 then 1 else 2 ** 32);
   function Selector (VA : Word) return Word is
     (2048 + ((VA - Shared) / 4096 - 1) * 72);
   function Bit (J : Offset) return Word is (2 ** Natural (J mod 64));

   procedure Mount (S : Slot; N : Node) is
      Page : constant Word := Word (S - 1);
      Manifest : constant Word := Shared + Page * 4096;
      VA, Addr, Old, Second : Word;
   begin
      Call (28, N.Actor, Block);
      for K in Key loop Store (Manifest + K * 8, 0); end loop;
      for F in Frame loop
         if N.Entries (F) /= Absent then
            VA := Alias (F);
            Call (9, N.Actor, F, VA, 0);
            Second := N.Picks (F).Other;
            if Second in Frame then
               Call (9, N.Actor, Second, Alias (Second), 0);
               Addr := Manifest + Selector (VA);
               Store (Addr, Alias (Second));
               for I in Chunk loop Store (Addr + 8 + I * 8, N.Picks (F).Bits (I)); end loop;
               VA := VA + 1;
            end if;
            Addr := Manifest + Row (N.Entries (F));
            Old := Load (Addr);
            Store (Addr, Old or (VA * Scale (N.Entries (F))));
         end if;
      end loop;
      Call (9, N.Actor, Page, Shared, 0);
      if N.State = Writing then
         for J in Offset loop Store (Shared + N.Scratch * 4096 + J * 8, 0); end loop;
         Call (9, N.Actor, N.Scratch, Output, 1);
      end if;
   end Mount;

   procedure Combine (N : in out Node; K : Key; F : Frame)
     with Post => (for all I in Frame =>
       (if I = F then N.Entries (I) = K and N.Picks (I) = Plain
        elsif N'Old.Entries (I) = K then N.Entries (I) = Absent and N.Picks (I) = Plain
        else N.Entries (I) = N'Old.Entries (I) and N.Picks (I) = N'Old.Picks (I)))
   is
   begin
      for I in Frame loop
         if I = F or N.Entries (I) = K then
            N.Entries (I) := (if I = F then K else Absent);
            N.Picks (I) := Plain;
         end if;
         pragma Loop_Invariant (for all J in Frame =>
           (if J <= I and J = F then N.Entries (J) = K and N.Picks (J) = Plain
            elsif J <= I and N'Loop_Entry.Entries (J) = K then
              N.Entries (J) = Absent and N.Picks (J) = Plain
            else N.Entries (J) = N'Loop_Entry.Entries (J)
              and N.Picks (J) = N'Loop_Entry.Picks (J)));
      end loop;
   end Combine;

   function Break_Even (Copy_Cost, Extra_Map : Word) return Word is
     (if Copy_Cost = 0 or Extra_Map = 0 then 0 else 1 + (Copy_Cost - 1) / Extra_Map);

   procedure Price (Copy_Cost, Extra_Map : Word) is
   begin
      Threshold := Break_Even (Copy_Cost, Extra_Map);
      Hot := (others => (others => (0, 0)));
   end Price;

   --  Only the issuer can address the physical pool in this window.
   --  Never use a source frame as the output, even with a sole reader.
   function Pool_Word (F : Frame; J : Offset) return Word is
     (Shared + F * 4096 + J * 8)
     with Post => Pool_Word'Result in Shared + F * 4096 .. Shared + F * 4096 + 4088;

   procedure Copy_Page (First, Second, Target : Frame; Bits : Bitmap)
     with Pre => Target /= First and Target /= Second
       and (for all S in Slot => not Holds (Table (S), Target))
   is
      From : Frame;
      V : Word;
   begin
      for J in Offset loop
         From := (if (Bits (J / 64) and Bit (J)) = 0 then First else Second);
         V := Load (Pool_Word (From, J));
         Store (Pool_Word (Target, J), V);
      end loop;
   end Copy_Page;

   --  Work on a private directory until the entire page is ready.
   --  Avoid is an optional second, unpublished reservation during fan-in.
   procedure Pack (N : in out Node; F : Frame; Avoid : Word; Target : out Word) is
      Other : constant Word := N.Picks (F).Other;
   begin
      Target := Spare (Avoid);
      if Other not in Frame or N.Entries (F) = Absent
        or Target not in Frame or Target = F or Target = Other
      then Target := 0; return; end if;
      Copy_Page (F, Other, Target, N.Picks (F).Bits);
      declare
         K : constant Key := N.Entries (F);
      begin
         Combine (N, K, Target);
      end;
   end Pack;

   procedure Redirect (S : Slot; N : Node)
     with Post =>
       Table (S).Entries = N.Entries and Table (S).Picks = N.Picks
       and Table (S).Generation = Table'Old (S).Generation
       and Table (S).Origin = Table'Old (S).Origin
       and Table (S).Partner = Table'Old (S).Partner
       and Table (S).Basis = Table'Old (S).Basis
       and Table (S).State = Table'Old (S).State
       and (for all J in Slot => (if J /= S then Table (J) = Table'Old (J)))
   is
   begin
      Table (S).Entries := N.Entries;
      Table (S).Picks := N.Picks;
   end Redirect;

   procedure Compact (Source : Handle; K : Key; Copied : out Boolean) is
      F : constant Word := Backing (Source, K);
      Target : Word;
      N : Node;
   begin
      Copied := False;
      if F not in Frame or Table (Source.Place).State /= Sealed then return; end if;
      N := Table (Source.Place);
      if N.Picks (F).Other not in Frame then return; end if;
      Pack (N, F, 0, Target);
      if Target /= 0 then
         Redirect (Source.Place, N);
         Copied := True;
      end if;
   end Compact;

   --  Online break-even rule. Charge completed mixed mounts. Before
   --  the next one, buy a copy if past extra mapping cost paid for it.
   --  With no free frame, continue sharing and retry on the next mount.
   procedure Adapt (Source : Handle) is
      S : constant Slot := Source.Place;
      Done : Boolean;
   begin
      for F in Frame loop
         if Table (S).Picks (F).Other in Frame and Table (S).Entries (F) in Key then
            if Hot (S, F).ID /= Source.Generation then
               Hot (S, F) := (Source.Generation, 0);
            end if;
            if Hot (S, F).Count >= Threshold then
               Compact (Source, Table (S).Entries (F), Done);
               if not Done then return; end if;
            else
               Hot (S, F).Count := Hot (S, F).Count + 1;
            end if;
         end if;
      end loop;
   end Adapt;

   procedure Bind (Source : Handle; Actor : Word; Write : Boolean; K : Key; H : out Handle) is
      F : Word := 0;
   begin
      H := Empty;
      if not Live (Source) or Table (Source.Place).State /= Sealed
        or Last = Word'Last or Actor = 0
        or (for some N of Table => N.Actor = Actor)
      then return; end if;
      if Write then
         F := Spare;
         if F = 0 then return; end if;
      end if;
      for S in Slot loop
         if Table (S).State = Vacant then
            if not Write and Threshold /= 0 then Adapt (Source); end if;
            Last := Last + 1;
            Table (S) := ((if Write then Writing else Reading), Last, Source.Generation,
                          Actor, Table (Source.Place).Entries, F, K, 0, Source.Generation,
                          Table (Source.Place).Picks);
            Mount (S, Table (S));
            H := (S, Last);
            return;
         end if;
      end loop;
   end Bind;

   procedure Fork (Source : Handle; Actor : Word; K : Key; Draft : out Handle) is
   begin
      Bind (Source, Actor, True, K, Draft);
   end Fork;
   procedure Share (Source : Handle; Actor : Word; Lease : out Handle) is
   begin
      Bind (Source, Actor, False, 0, Lease);
   end Share;

   procedure Publish (N : in out Node)
     with Pre => N.State = Writing and N.Scratch in Frame,
       Post => N.State = Sealed and N.Actor = 0 and N.Scratch = 0
         and N.Generation = N'Old.Generation and N.Origin = N'Old.Origin
         and (for all F in Frame =>
           N.Picks (F) = (if F = N'Old.Scratch or N'Old.Entries (F) = N'Old.Changed
                          then Plain else N'Old.Picks (F)))
         and (for all F in Frame =>
           N.Entries (F) = (if F = N'Old.Scratch then N'Old.Changed
                            elsif N'Old.Entries (F) = N'Old.Changed then Absent
                            else N'Old.Entries (F)))
   is
   begin
      for F in Frame loop
         if N.Entries (F) = N.Changed then
            N.Entries (F) := Absent;
            N.Picks (F) := Plain;
         end if;
         pragma Loop_Invariant (for all J in Frame =>
            N.Picks (J) = (if J <= F and N'Loop_Entry.Entries (J) = N.Changed
                           then Plain else N'Loop_Entry.Picks (J)));
         pragma Loop_Invariant (for all J in Frame =>
            N.Entries (J) = (if J <= F and N'Loop_Entry.Entries (J) = N.Changed
                             then Absent else N'Loop_Entry.Entries (J)));
      end loop;
      N.Picks (N.Scratch) := Plain;
      N.Entries (N.Scratch) := N.Changed;
      N.Scratch := 0;
      N.Actor := 0;
      N.State := Sealed;
   end Publish;

   procedure Finish (H : Handle; Status : out Word; Published : out Boolean) is
      N : Node renames Table (H.Place);
      R : Report;
   begin
      Published := False;
      Status := 1;
      if not Live (H) or N.State not in Reading | Writing then return; end if;
      Control (5, N.Actor, 0, 0, 0, R);
      Status := R.Status;
      --  Only these outcomes certify retirement of this finite actor.
      if R.Status not in 0 | 4 | 5 then return; end if;
      if N.State = Writing and R.Status = 0 and R.Value = Commit and N.Scratch in Frame then
         Publish (N);
         Published := True;
      else
         N := Clear;
      end if;
   end Finish;

   procedure Release (H : Handle; Released : out Boolean)
     with Post => (if Released then not Live (H) else Table = Table'Old)
       and (for all S in Slot => (if S /= H.Place then Table (S) = Table'Old (S)))
   is
   begin
      Released := Live (H) and Table (H.Place).State = Sealed;
      if Released then Table (H.Place) := Clear; end if;
   end Release;
   procedure Drop (H : Handle; Released : out Boolean) is
   begin
      Release (H, Released);
   end Drop;

   Left_VA  : constant Word := Shared + 10 * 4096;
   Right_VA : constant Word := Shared + 11 * 4096;
   Mailbox  : constant Word := Shared + 21 * 4096;

   type Decision is (Keep_Left, Take_Right, Disagree);
   function Choose (Base, L, R : Word) return Decision
   is (if L = R or R = Base then Keep_Left
       elsif L = Base then Take_Right else Disagree)
     with Post =>
       (Choose'Result = Disagree) = (L /= R and L /= Base and R /= Base)
       and (if Choose'Result = Take_Right then L = Base and R /= L)
       and (if Choose'Result = Keep_Left then L = R or R = Base);

   --  The comparison actor receives only read mappings to the inputs.
   --  It can write a mask, never either version of the data.
   procedure Resolve is
      K : constant Word := Load (Output + 64);
      B, L, R : Word;
      Bits : Bitmap := (others => 0);
   begin
      if K not in Key then Fail; end if;
      for J in Offset loop
         B := Read (K, J);
         L := Load (Left_VA + 8 * J);
         R := Load (Right_VA + 8 * J);
         case Choose (B, L, R) is
            when Keep_Left => null;
            when Take_Right => Bits (J / 64) := Bits (J / 64) or Bit (J);
            when Disagree => Call (2, J + 1); return;
         end case;
      end loop;
      for I in Chunk loop Store (Output + I * 8, Bits (I)); end loop;
      Call (2, Commit);
   end Resolve;

   --  The single issuer holds all inputs through this synchronous turn.
   --  Use the vacant result slot's manifest until the resolver is collected.
   procedure Compare (S : Slot; Source : Node; L, R : Frame; K : Key; Limit : Word;
                      Bits : out Bitmap; Status : out Outcome; At_Word : out Offset) is
      Reply : Report;
      Reader : Node := Source;
   begin
      Bits := (others => 0);
      Status := Unavailable;
      At_Word := 0;
      Control (1, Resolver_Role, 0, 0, Limit, Reply);
      if Reply.Status /= 0 then return; end if;
      Reader.Actor := Reply.Value;
      Reader.State := Reading;
      Mount (S, Reader);
      Call (9, Reader.Actor, L, Left_VA, 0);
      Call (9, Reader.Actor, R, Right_VA, 0);
      Store (Mailbox + 64, K);
      Call (9, Reader.Actor, 21, Output, 1);
      loop
         Control (4, Reader.Actor, Limit, 0, 0, Reply);
         exit when Reply.Status /= 6;
      end loop;
      Control (5, Reader.Actor, 0, 0, 0, Reply);
      Require (Reply.Status in 0 | 4 | 5);
      if Reply.Status /= 0 then return; end if;
      if Reply.Value in 1 .. 512 then
         At_Word := Reply.Value - 1;
         Status := Conflict;
      elsif Reply.Value = Commit then
         for I in Chunk loop Bits (I) := Load (Mailbox + 8 * I); end loop;
         Status := Joined;
      end if;
   end Compare;

   procedure Install (S : Slot; N : Node; H : out Handle)
     with Pre => Table (S).State = Vacant and Last < Word'Last,
       Post => Last = Last'Old + 1 and H = (S, Last)
         and Table (S).State = Sealed and Table (S).Generation = Last
         and Table (S).Entries = N.Entries and Table (S).Picks = N.Picks
         and (for all I in Slot => (if I /= S then Table (I) = Table'Old (I)))
   is
   begin
      Last := Last + 1;
      Table (S) := N;
      Table (S).State := Sealed;
      Table (S).Generation := Last;
      H := (S, Last);
   end Install;

   procedure Merge (Source, Left, Right : Handle; Limit : Word;
                    Result : out Handle; Status : out Outcome; At_Word : out Offset) is
      A : Node renames Table (Left.Place);
      B : Node renames Table (Right.Place);
      L, R, Reserved : Word;
      N, Other : Node;
      Bits : Bitmap;
   begin
      Result := Empty;
      At_Word := 0;
      Status := Invalid;
      if not Live (Source) or not Live (Left) or not Live (Right) or Left = Right
        or Table (Source.Place).State /= Sealed or A.State /= Sealed or B.State /= Sealed
        or A.Basis /= Source.Generation or B.Basis /= Source.Generation
      then return; end if;
      L := Backing (Left, A.Changed);
      R := Backing (Right, B.Changed);
      if L not in Frame or R not in Frame or L = R then return; end if;
      Status := Full;
      if Last = Word'Last then return; end if;
      for S in Slot loop
         if Table (S).State = Vacant then
            N := A;
            N.Origin := Left.Generation;
            N.Partner := Right.Generation;
            if A.Changed /= B.Changed then
               Combine (N, B.Changed, R);
               N.Picks (R) := B.Picks (R);
               N.Basis := 0;
            else
               --  The binary selector can name two frames. Flatten mixed
               --  operands privately before a wider join. On failure neither
               --  input changes, and uninstalled frames remain spare.
               Reserved := 0;
               if A.Picks (L).Other /= 0 then
                  Pack (N, L, 0, Reserved);
                  if Reserved not in Frame then return; end if;
                  L := Reserved;
               end if;
               if B.Picks (R).Other /= 0 then
                  Other := B;
                  declare
                     Temp : Word;
                  begin
                     Pack (Other, R, Reserved, Temp);
                     if Temp not in Frame then return; end if;
                     R := Temp;
                  end;
               end if;
               if Limit not in 1 .. 2 ** 31 - 1 then Status := Unavailable; return; end if;
               Compare (S, Table (Source.Place), L, R, A.Changed, Limit, Bits, Status, At_Word);
               if Status /= Joined then return; end if;
               if (for all X of Bits => X = Word'Last) then
                  Combine (N, B.Changed, R);
               elsif (for some X of Bits => X /= 0) then
                  N.Picks (L) := (R, Bits);
               end if;
            end if;
            Install (S, N, Result);
            Status := Joined;
            return;
         end if;
      end loop;
   end Merge;

   function Read (K : Key; J : Offset) return Word is
      Pair : constant Word := Load (Shared + Row (K));
      VA : Word := (Pair / Scale (K)) mod 2 ** 32;
      Addr, Bits : Word;
   begin
      if VA = 0 then return Data (Address (K, J)); end if;
      if VA mod 2 = 1 then
         VA := VA - 1;
         Addr := Shared + Selector (VA);
         Bits := Load (Addr + 8 + (J / 64) * 8);
         if (Bits and Bit (J)) /= 0 then VA := Load (Addr); end if;
      end if;
      return Load (VA + J * 8);
   end Read;

   procedure Edit (K : Key; J : Offset; V : Word) is
      Old : Word;
   begin
      for I in Offset loop
         Old := Read (K, I);
         Store (Output + 8 * I, Old);
      end loop;
      Store (Output + 8 * J, V);
   end Edit;
end Page_Trees;
