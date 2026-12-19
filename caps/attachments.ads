with Authority; use Authority;
with Keel; use Keel;
with Rendezvous; use Rendezvous;

--  Test-only reply extensions. The ordinary IPC benchmark omits this wrapper.
--  In this boot configuration only the server controls gate 2.
procedure Attachments (ESR, Now : Word; B : in out Bank)
  with SPARK_Mode, Export, Convention => C, External_Name => "ipc_attachments",
    Post => (if Grants /= Grants'Old then
               State'Old.Owner = Server and State.Owner = Client
               and B.Next = Offset (Client) and ESR in 16#5600_0002# .. 16#5600_0003#)
      and (if Grants.Current /= Grants'Old.Current then
             ESR = 16#5600_0003# and Can_Revoke (Grants'Old, B'Old.Service (2)))
      and (if Valid_History (Grants'Old) then Valid_History (Grants));
