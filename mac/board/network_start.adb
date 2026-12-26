with Pages; use Pages;
with Start;
with Vsock;
with Services; use Services;
with Desktop_Ports; use Desktop_Ports;

--  First-actor-only PCI pages. The two polled disks use slots 5,6.
--  Slot 7 carries vsock. Slot 1 is present on the networked board.
procedure Network_Start (Role, Hz, CPUs, Grant, Period : Word) with SPARK_Mode is
   function Read (A : Word) return Word with Import, Convention => C,
     External_Name => "read_word", Volatile_Function, Global => (Input => Environment);
   procedure Half (A, V : Word) with Import, Convention => C,
     External_Name => "write_half", Global => (In_Out => Environment), Always_Terminates;
   procedure Write (A, V : Word) with Import, Convention => C,
     External_Name => "write_word", Global => (In_Out => Environment), Always_Terminates;
   procedure Barrier with Import, Convention => C, External_Name => "barrier",
     Global => (In_Out => Environment), Always_Terminates;
   Device : Word;
   procedure Configure (Page, Id, BAR, Flags : Word) is
      Value : Word;
   begin
      Value := Read (Page);
      Require (Value = Id);
      Half (Page + 4, 0);
      Write (Page + 16, BAR);
      Write (Page + 20, 0);
      Half (Page + 4, Flags);
      Barrier;
   end Configure;
begin
   if Role = 0 then
      Configure (16#4017_0000#, 16#1042_1AF4#, 16#5100_0000#, 16#406#);
      Configure (16#4017_1000#, 16#1042_1AF4#, 16#5200_0000#, 16#406#);
      Configure (16#4017_2000#, 16#1053_1AF4#, 16#5000_0000#, 6);
      Device := Read (16#4017_3000#);
      if Device = 16#1041_1AF4# then
         Configure (16#4017_3000#, Device, 16#5300_0000#, 6);
      end if;
   end if;
   if Role = Driver then
      declare
         Generation : constant Word := Load (Incarnation);
      begin
         if Generation > Vsock.Local_Port'Last - Vsock.Local_Port'First then Fail; end if;
         Vsock.Open (Vsock.Local_Port'First + Generation);
      end;
   end if;
   Start (Role, Hz, CPUs, Grant, Period);
end Network_Start;
