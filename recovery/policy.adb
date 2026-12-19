package body Policy with SPARK_Mode is
   procedure Init (B : out Book; Shared : Word) is
   begin
      B := ((others => (0, Free)), (if Shared = 0 then (2, 2) else (4, 0)), Shared);
   end Init;

   procedure Step (B : in out Book; Id, Op, Ticket : Word; Reply : out Word) is
   begin
      Reply := 0;
      if Id not in Principal then return; end if;
      declare
         J : Record_State renames B.Jobs (Id);
         Key : constant Principal := Account (B, Id);
         N : Credits renames B.Left (Key);
      begin
         if Op = Admit then
            if J.Status /= Free or Ticket <= J.Last or N = 0 then return; end if;
            N := N - 1;
            J := (Ticket, Held);
         elsif J.Last /= Ticket then
            return;
         elsif Op = Complete and J.Status = Held and N < Credits'Last then
            N := N + 1;
            J.Status := Free;
         elsif Op = Abandon and J.Status = Held then
            J.Status := Repairing;
         elsif Op in Repaired | Timeout and J.Status = Repairing then
            J.Status := (if Op = Repaired then Free else Quarantined);
         else
            return;
         end if;
         Reply := 1;
      end;
   end Step;
end Policy;
