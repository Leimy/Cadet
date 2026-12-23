package body Programs with SPARK_Mode is
   subtype Name_Index is Integer range 5 .. 9;
   subtype Record_Index is Integer range Parent .. Draft;
   function Matches (P : Page; A : Name_Index; M : Message; B : Name_Index)
                     return Boolean is
     (for all I in 0 .. 3 => P (A+I) = M (B+I));

   procedure Describe (P : Page; Child : Boolean; M : out Message) is
      Start : constant Record_Index := (if Child then Draft else Parent);
   begin
      Reset (M, OK);
      M (1) := (if Child then P (2) else P (1));
      M (2) := (if Child then P (3) else 0);
      M (3) := P (0);
      for I in 0 .. 3 loop
         M (5+I) := P ((if Child then 9 else 5)+I);
         if Child then M (9+I) := P (5+I); end if;
      end loop;
      M (4) := P (Start);
      for I in 0 .. 127 loop
         M (13+I) := P (Start+1+I);
      end loop;
      if Child then M (141) := P (4); end if;
   end Describe;

   procedure Apply (P : in out Page; Owner : Boolean; Req : Message;
                    Reply : out Message; Changed : out Boolean) is
      Child : Boolean := Targets_Draft (P, Req);
      Op : constant Word := Req (0);
      Rev : constant Word := P (0) + 1;
      Start : constant Record_Index := (if Child then Draft else Parent);
   begin
      Changed := False;
      if not Permitted (Owner, P (4) = 1, Child, Op) then
         Reset (Reply, Denied);
         return;
      end if;
      if Req (5) = 0 or Req (4) > 1024 then
         Reset (Reply, Invalid);
         return;
      end if;
      if Op = Create then
         if P (1) /= 0 then Reset (Reply, Exists); return; end if;
         if Child then Reset (Reply, Invalid); return; end if;
      elsif not Child and (P (1) = 0 or not Matches (P, 5, Req, 5)) then
         Reset (Reply, Missing);
         return;
      elsif Op = Fetch then
         Describe (P, Child, Reply);
         return;
      elsif Req (1) /= (if Child then P (2) else P (1)) then
         Reset (Reply, Stale);
         return;
      end if;
      if Rev >= 2**63 then Reset (Reply, Invalid); return; end if;

      if Op = Create or Op = Save then
         if Op = Create then
            for I in 0 .. 3 loop P (5+I) := Req (5+I); end loop;
         end if;
         P (Start) := Req (4);
         for I in 0 .. 127 loop
            P (Start+1+I) := Req (13+I);
            pragma Loop_Invariant
              (for all J in Page_Index =>
                  (if J <= Start or J > Start + 128 then P (J) = P'Loop_Entry (J)));
         end loop;
         if Child then P (2) := Rev; else P (1) := Rev; end if;
      elsif Op = Fork and not Child and Req (9) /= 0 and not Matches (P, 5, Req, 9) then
         if P (2) /= 0 then Reset (Reply, Exists); return; end if;
         P (2) := Rev;
         P (3) := P (1);
         P (4) := 0;
         for I in 0 .. 3 loop P (9+I) := Req (9+I); end loop;
         P (Draft .. Draft+128) := P (Parent .. Parent+128);
         Child := True;
      elsif (Op = Authorize or Op = Revoke) and Child then
         P (4) := (if Op = Authorize then 1 else 0);
         P (2) := Rev;
      elsif Op = Publish and Child then
         if P (3) /= P (1) then Reset (Reply, Conflict); return; end if;
         P (Parent .. Parent+128) := P (Draft .. Draft+128);
         P (1) := Rev;
         P (2) := Rev;
         P (3) := Rev;
         Child := False;
      else
         Reset (Reply, Invalid);
         return;
      end if;
      P (0) := Rev;
      Changed := True;
      Describe (P, Child, Reply);
   end Apply;
end Programs;
