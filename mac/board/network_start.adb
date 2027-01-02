with Pages; use Pages;
with Start;
with Vsock;
with Services; use Services;
with Desktop_Ports; use Desktop_Ports;

--  The Apple board enumerates optional devices before or after vsock.
--  Keep device selection and BAR programming in init, outside Keel.
procedure Network_Start (Role, Hz, CPUs, Grant, Period : Word) with SPARK_Mode is
   function Read (A : Word) return Word with Import, Convention => C,
     External_Name => "read_word", Volatile_Function, Global => (Input => Environment);
   procedure Half (A, V : Word) with Import, Convention => C,
     External_Name => "write_half", Global => (In_Out => Environment), Always_Terminates;
   procedure Write (A, V : Word) with Import, Convention => C,
     External_Name => "write_word", Global => (In_Out => Environment), Always_Terminates;
   procedure Barrier with Import, Convention => C, External_Name => "barrier",
     Global => (In_Out => Environment), Always_Terminates;
   Device, Page : Word;
   Disks : Natural range 0 .. 3 := 0;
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
      for Slot in Word range 0 .. 5 loop
         Page := 16#4017_0000# + Slot * 4096;
         Device := Read (Page);
         case Device is
            when 16#1042_1AF4# =>
               case Disks is
                  when 0 => Configure (Page, Device, 16#5100_0000#, 16#406#);
                  when 1 => Configure (Page, Device, 16#5200_0000#, 16#406#);
                  when 2 => Configure (Page, Device, 16#5400_0000#, 16#406#);
                  when others => Fail;
               end case;
               Disks := Disks + 1;
            when 16#1053_1AF4# => Configure (Page, Device, 16#5000_0000#, 6);
            when 16#1041_1AF4# => Configure (Page, Device, 16#5300_0000#, 6);
            when 16#1044_1AF4# => Configure (Page, Device, 16#5500_0000#, 16#406#);
            when others => null;
         end case;
      end loop;
      Require (Disks >= 2);
      if Period >= 2 ** 62 then
         Require (Disks = 2 and CPUs in 4 .. 16);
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
   if Role = Driver then
      declare
         State : Vsock.Reset_State;
      begin
         Vsock.Begin_Reset (State);
         Vsock.Poll_Reset (State, 100_000);
         Require (Vsock.Released (State));
         Store (Serial_Page, 0);
         Call (2, 0);
         Fail;
      end;
   end if;
end Network_Start;
