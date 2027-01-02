with Pages; use Pages;
with Services; use Services;
with Desktop_Ports; use Desktop_Ports;
with Desktop;
with Launch;
with Platform;
--  One read-only program, independent address spaces. Only this EL0
--  bootstrap interprets entry arguments as desktop roles.
procedure Start (Role, Hz, CPUs, Grant, Period : Word) with SPARK_Mode is
   CPU : Word;
begin
   Require (CPUs in 2 .. 36 and Hz >= 1000);
   case Role is
      when 0 =>
         if Platform.Apple and Period >= 2 ** 62 then
            Launch (Hz, CPUs, Grant, Hz * 16 / 1000, Hz / 250, Hz / 100,
                    Ticket => Period mod 2 ** 62);
            CPU := Load (16#4015_0FF8#);
            Call (2, (if CPU = 16#4B45_454C# then 16#4B5# else 0));
            Fail;
         else
            Launch (Hz, CPUs, Grant, Period, Hz / 250, Hz / 100,
                    Reservations => (if Platform.Apple then 11 else 10));
         end if;
      when 60 =>
         --  Trial entry before releasing any secondary or touching devices.
         Require (Platform.Apple and CPUs in 4 .. 16 and Period in 1 .. 255);
         Store (16#4010_7000#, Period);
         CPU := Load (16#4010_7000#);
         if CPU = Period then Call (2, 16#4B5#); end if;
         Fail;
      when Coordinator =>
         CPU := Core;
         if CPU = 0 then Connect (CPUs); end if;
         Desktop (Hz, CPUs);
      when Driver => Serial;
      when others => Schedule (Role, CPUs, Hz);
   end case;
end Start;
