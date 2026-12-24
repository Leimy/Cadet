with Pages; use Pages;
with Services; use Services;
with Desktop_Ports; use Desktop_Ports;
with Desktop;
with Launch;
--  One read-only program, independent address spaces. Only this EL0
--  bootstrap interprets entry arguments as desktop roles.
procedure Start (Role, Hz, CPUs, Grant, Period : Word) with SPARK_Mode is
   CPU : Word;
begin
   Require (CPUs in 2 .. 36 and Hz >= 1000);
   case Role is
      when 0 =>
         Launch (Hz, CPUs, Grant, Period, Hz / 250, Hz / 100);
      when Coordinator =>
         CPU := Core;
         if CPU = 0 then Connect (CPUs); end if;
         Desktop (Hz, CPUs);
      when Driver => Serial;
      when others => Schedule (Role, CPUs, Hz);
   end case;
end Start;
