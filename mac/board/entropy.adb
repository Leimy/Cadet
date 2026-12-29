with Pages; use Pages;
with Desktop_Ports; use Desktop_Ports;
-- One polled VirtIO entropy request at EL0 boot. The descriptor and
-- the entire output buffer live within the single granted DMA page.
function Entropy return Word with SPARK_Mode is
   BAR : constant Word := 16#400C_8000#;
   Pool : constant Word := 16#400B_6000#;
   Bus : constant Word := 16#7041_C000#;
   Bytes : constant Word := 96;
   function Allowed (P, Size : Word) return Boolean is
     (Size in 1 | 2 | 4 and then P mod Size = 0 and then
        (P in BAR .. BAR + 4096 - Size or else
         P in BAR + 8192 .. BAR + 12288 - Size or else
         P in Pool .. Pool + 4096 - Size));
   function R8 (P : Word) return Word with Import, Convention => C,
     External_Name => "peek8", Pre => Allowed (P, 1), Volatile_Function, Global => (Input => Environment);
   function R16 (P : Word) return Word with Import, Convention => C,
     External_Name => "peek16", Pre => Allowed (P, 2), Volatile_Function, Global => (Input => Environment);
   function R32 (P : Word) return Word with Import, Convention => C,
     External_Name => "peek32", Pre => Allowed (P, 4), Volatile_Function, Global => (Input => Environment);
   procedure W8 (P, V : Word) with Import, Convention => C, Always_Terminates,
     External_Name => "poke8", Pre => Allowed (P, 1), Global => (In_Out => Environment);
   procedure W16 (P, V : Word) with Import, Convention => C, Always_Terminates,
     External_Name => "poke16", Pre => Allowed (P, 2), Global => (In_Out => Environment);
   procedure W32 (P, V : Word) with Import, Convention => C, Always_Terminates,
     External_Name => "poke32", Pre => Allowed (P, 4), Global => (In_Out => Environment);
   procedure Fence with Import, Convention => C, Always_Terminates,
     External_Name => "barrier", Global => (In_Out => Environment);
   V, Door : Word;
begin
   W8 (BAR+20, 0);
   V := R8 (BAR+20);
   for I in 1 .. 1024 loop
      exit when V = 0;
      if I = 1024 then return 0; end if;
      V := R8 (BAR+20);
   end loop;
   W8 (BAR+20, 1); W8 (BAR+20, 3);
   W32 (BAR, 1); V := R32 (BAR+4);
   if (V and 1) = 0 then return 0; end if;
   W32 (BAR+8, 0); W32 (BAR+12, 0);
   W32 (BAR+8, 1); W32 (BAR+12, 1);
   W8 (BAR+20, 11);
   V := R8 (BAR+20);
   if V /= 11 then return 0; end if;
   for I in Word range 0 .. 511 loop W32 (Pool+4*I, 0); end loop;
   W16 (BAR+22, 0); V := R16 (BAR+24);
   if V < 8 then return 0; end if;
   W16 (BAR+24, 8);
   W32 (BAR+32, Bus); W32 (BAR+36, 0);
   W32 (BAR+40, Bus+128); W32 (BAR+44, 0);
   W32 (BAR+48, Bus+160); W32 (BAR+52, 0);
   Door := R16 (BAR+30);
   if Door >= 1024 then return 0; end if;
   W16 (Pool+128, 1);
   pragma Assert (Bus mod 4096 = 0 and 512 + Bytes <= 4096);
   W32 (Pool, Bus+512); W32 (Pool+8, Bytes); W16 (Pool+12, 2);
   Fence;
   W16 (BAR+28, 1); W8 (BAR+20, 15);
   Fence;
   W16 (Pool+130, 1); Fence;
   W16 (BAR+8192+4*Door, 0);
   for I in 1 .. 1_000_000 loop
      V := R16 (Pool+162);
      exit when V = 1;
      if I = 1_000_000 then return 0; end if;
   end loop;
   Fence;
   V := R32 (Pool+164);
   if V /= 0 then return 0; end if;
   V := R32 (Pool+168);
   return (if V = Bytes then 1 else 0);
end Entropy;
