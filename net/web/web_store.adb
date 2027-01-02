with Environments;
with Channels; use Channels;
with Journal;
with Programs;
--  Only the REPL can submit edits. The HTTP actor receives the
--  committed parent, never a draft, selector, disk handle or write path.
procedure Web_Store (Startup : Word) with SPARK_Mode is
   pragma Unreferenced (Startup);
   Public_Page : constant Word := 16#400C_4000#;
   Site : constant Word := 16#6574_6973#; -- "site", little endian
   Welcome : constant String := "<h1>Cadet on Keel</h1><p>Served from a guest Space.</p>";
   P : Page := (others => 0);
   --  This second journal has its own parent, fork and revisions. Its
   --  contents are definitions. Only the REPL understands their encoding.
   Env : Page := (others => 0);
   Env_Status : Word := Missing;
   Repl : constant Word := Environments.Repl;
   Req, Reply : Message;
   Sequence, Ticket, Served : Word := 0;
   Next : Word;
   Status : Word := Missing;

   procedure Expose (Committed : Page)
     with Pre => Status = OK and Committed (1) > Served
                   and Committed (Programs.Parent) in 1 .. 320,
          Post => Served = Committed (1)
   is
   begin
      for I in 1 .. 40 loop
         Store (Public_Page + 8 + Word (I) * 8, Committed (Programs.Parent + I));
      end loop;
      Store (Public_Page + 8, Committed (Programs.Parent));
      Served := Committed (1);
      Store (Public_Page, Served);
   end Expose;

   function Named (Label : Word; M : Message) return Boolean is
     (M (9) = Label and (for all J in 10 .. 12 => M (J) = 0));

   function Duplicate (Other : Page; M : Message) return Boolean is
     (Other (2) /= 0 and (for all J in 9 .. 12 => Other (J) = M (J)));

   procedure Definitions
     with Post => Served = Served'Old and P = P'Old
   is
      Previous : Word;
   begin
      if Env_Status = Missing then
         Journal.Recover (Ticket, Env, Env_Status, Journal.Environment);
      end if;
      if Env_Status /= OK then Reset (Reply, Env_Status); return; end if;
      if Req (0) = Fork and (Named (Site, Req) or Duplicate (P, Req)) then
         Reset (Reply, Exists); return;
      end if;
      Previous := Env (0);
      Environments.Apply (Env, Req, Reply);
      if Previous /= Env (0) then
         Journal.Commit (Ticket, Env, Env_Status, Journal.Environment);
         if Env_Status /= OK then Reset (Reply, Env_Status); end if;
      end if;
   end Definitions;

   procedure Serve
     with Post => Served >= Served'Old and
       (if Served /= Served'Old then Status = OK and Served = P (1))
   is
      Changed : Boolean := False;
      Initial : Message := (others => 0);
      J : Field;
   begin
      if Status = Missing then
         Journal.Recover (Ticket, P, Status);
      end if;
      if Status /= OK then Reset (Reply, Status); return; end if;
      if not Programs.Valid (P) then Reset (Reply, Damaged); return; end if;
      if P (0) = 0 then
         Initial (0) := Create;
         Initial (5) := Site;
         Initial (4) := Welcome'Length;
         for I in Welcome'Range loop
            J := 13 + (I - 1) / 8;
            Initial (J) := Initial (J) or Word (Character'Pos (Welcome (I))) * 2 ** (8 * ((I - 1) mod 8));
         end loop;
         Programs.Apply (P, True, Initial, Reply, Changed);
         if not Changed or Reply (0) /= OK then
            Status := Damaged;
            Reset (Reply, Status);
            return;
         end if;
         Reset (Reply, OK);
      elsif Req (0) = 0 then
         Reset (Reply, OK);
      elsif Req (0) = Fork and (Named (Repl, Req) or Duplicate (Env, Req)) then
         Reset (Reply, Exists);
      elsif Req (0) not in Fork | Fetch | Save | Publish
        or (Req (0) = Save and Req (4) not in 1 .. 320)
      then
         Reset (Reply, Invalid);
      else
         Programs.Apply (P, True, Req, Reply, Changed);
      end if;
      if P (1) = 0 or P (5) /= Site or P (Programs.Parent) not in 1 .. 320
        or P (Programs.Draft) > 320 then
         Status := Damaged;
      elsif Changed then
         Journal.Commit (Ticket, P, Status);
      end if;
      --  On ambiguous I/O failure stop accepting edits until reboot.
      if Status /= OK then Reset (Reply, Status); return; end if;
      if P (1) > Served then Expose (P); end if;
   end Serve;
begin
   loop
      Next := Load (Up_In);
      if Next = Sequence + 1 then
         Read (Up_In + 8, Req);
         if Req (141) = 1 then Definitions;
         else Serve; end if;
         Write (Up_Out + 8, Reply);
         Store (Up_Out + 8 + 142 * 8, Served);
         Sequence := Next;
         Store (Up_Out, Sequence);
         Signal (1);
      else
         Sleep;
      end if;
   end loop;
end Web_Store;
