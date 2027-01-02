with Programs;
package body Environments with SPARK_Mode is
   Selected : constant := Programs.Draft + 129;
   Switch : constant Word := 9;
   --  A switch changes only the journal sequence and the active binding.
   --  Neither definition set nor its content revision changes.
   procedure Choose (Env : in out Page; Child : Boolean)
     with Pre => Env (0) < 2 ** 63 - 1,
          Post => Env (0) = Env'Old (0) + 1
            and Env (Selected) = Boolean'Pos (Child)
            and Env (1 .. Selected - 1) = Env'Old (1 .. Selected - 1)
   is
   begin
      Env (Selected) := Boolean'Pos (Child);
      Env (0) := Env (0) + 1;
   end Choose;

   --  Dependency analysis belongs to the REPL. Its candidate can only
   --  replace the exact pair of snapshots it checked, on the fork's base.
   procedure Merge (Env : in out Page; Req : Message; Reply : out Message; Changed : out Boolean)
     with Pre => Programs.Valid (Env),
          Post => (if Changed then
                     Programs.Targets_Draft (Env'Old, Req)
                     and Req (1) = Env'Old (2) and Req (2) = Env'Old (1)
                     and Env'Old (3) = Env'Old (1)
                   else Env = Env'Old)
   is
      Edit : Message := Req;
   begin
      Changed := False;
      if not Programs.Targets_Draft (Env, Req) then Reset (Reply, Missing); return; end if;
      if Req (1) /= Env (2) then Reset (Reply, Stale); return; end if;
      if Env (1) /= Env (3) or Req (2) /= Env (1) then
         Reset (Reply, Conflict); return;
      end if;
      Edit (0) := Save;
      Edit (1) := Env (1);
      for J in 5 .. 8 loop Edit (J) := Env (J); end loop;
      Programs.Apply (Env, True, Edit, Reply, Changed);
      if Changed then
         Env (2) := Env (1);
         Env (3) := Env (1);
      end if;
   end Merge;

   procedure Apply (Env : in out Page; Req : Message; Reply : out Message) is
      Changed : Boolean;
      Edit : Message := Req;
      Op : constant Word := Req (0);
      Child : Boolean;
   begin
      if not Programs.Valid (Env) or Env (Selected) > 1
        or (Env (Selected) = 1 and Env (2) = 0)
        or (Env (0) /= 0 and (Env (1) = 0 or Env (5) /= Repl))
      then
         Reset (Reply, Damaged);
         return;
      end if;
      Child := Programs.Targets_Draft (Env, Req);
      if Env (0) = 0 and Op = Fetch and Req (5) = Repl
        and (for all I in 6 .. 8 => Req (I) = 0)
      then
         Edit := (0 => Create, 5 => Repl, others => 0);
         Programs.Apply (Env, True, Edit, Reply, Changed);
      elsif Op = Switch then
         Edit (0) := Fetch;
         Programs.Apply (Env, True, Edit, Reply, Changed);
         if Reply (0) /= OK then return; end if;
         if Req (1) /= Reply (1) then Reset (Reply, Stale); return; end if;
         if Env (Selected) /= Boolean'Pos (Child) then
            if Env (0) >= 2 ** 63 - 1 then Reset (Reply, Invalid); return; end if;
            Choose (Env, Child);
         end if;
      elsif Op = Publish then
         Merge (Env, Req, Reply, Changed);
      elsif Op in Fetch | Fork | Save then
         Programs.Apply (Env, True, Req, Reply, Changed);
      else
         Reset (Reply, Invalid); return;
      end if;
      if Reply (0) = OK then
         for J in 9 .. 12 loop Reply (J) := Env (J); end loop;
         Reply (141) := Env (Selected);
      end if;
   end Apply;

end Environments;
