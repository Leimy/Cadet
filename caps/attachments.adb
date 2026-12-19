with Authority; use Authority;
with Keel; use Keel;
with Rendezvous; use Rendezvous;

--  Test-only reply extensions. The ordinary IPC benchmark omits this wrapper.
--  In this boot configuration only the server controls gate 2.
procedure Attachments (ESR, Now : Word; B : in out Bank)
  with SPARK_Mode
is
   Give_Reply   : constant Word := 16#5600_0002#;
   Revoke_Reply : constant Word := 16#5600_0003#;
   Source : constant Word := B.Service (2);
   Dest   : constant Word := B.Caller (2);
begin
   if ESR not in Give_Reply | Revoke_Reply then
      Dispatch (ESR, Now, B);
      return;
   end if;

   if State.Owner /= Server then
      B.Next := Halt;
      return;
   end if;
   --  Reject malformed extensions through normal IPC accounting. Invalid
   --  operation 0 keeps the sender running without committing the reply.
   if (ESR = Give_Reply and then not Can_Give (Grants, Source, Dest))
     or else (ESR = Revoke_Reply and then not Can_Revoke (Grants, Source))
   then
      declare
         Op : constant Word := B.Service (8);
      begin
         B.Service (8) := 0;
         Dispatch (Syscall, Now, B);
         B.Service (8) := Op;
      end;
      return;
   end if;
   Dispatch (Syscall, Now, B);
   if B.Next = Offset (Client) then
      if ESR = Give_Reply then
         Give (Grants, Source, Dest);
      else
         Revoke (Grants, Source);
      end if;
   end if;
end Attachments;
