with Actors; use Actors;
with Grants; use Grants;
function Parallel (Arg, Mask, Spare, Budget, Hz, CPUs : Word) return Word
  with SPARK_Mode, Side_Effects
is
   use type Word;
   procedure Send (Id, Core, Limit : Word; R : out Receipt)
     with Import, Convention => C, External_Name => "run_on",
          Global => (In_Out => Kernel), Always_Terminates;
   function Counter return Word with Import, Convention => C,
     External_Name => "read_counter", Volatile_Function, Global => null;
   function Processor return Word with Import, Convention => C,
     External_Name => "read_core", Volatile_Function, Global => null;
   type List is array (1 .. 3) of Word;
   Ids : List;
   Spinner : Word;
   R : Receipt;
   First, Now, PE, Latest, Earliest : Word;
   Span : constant Word := Hz / 100;
   Start_Mask : constant Word := 2 ** 56 - 1;
   procedure Fail with Import, Convention => C, External_Name => "__gnat_last_chance_handler",
     No_Return, Global => null;
   procedure Require (Test : Boolean) is
   begin
      if not Test then
         Put ("FAIL parallel check" & ASCII.LF);
         Fail;
      end if;
   end Require;
begin
   PE := Processor;
   if Arg /= 0 then
      First := Counter;
      loop
         Now := Counter;
         exit when Now - First >= Span and then Arg /= 99;
      end loop;
      Require (Now - First < 3 * Span);
      return PE * 2 ** 56 + (First and Start_Mask);
   end if;
   Require (PE = 0 and Mask = 3 and Spare >= 3 and Budget > 10 * Span and CPUs >= 4);
   Put ("online="); Put (CPUs); Put (ASCII.LF & "PEs");
   for I in Ids'Range loop
      Create (Construct, 0, 0, 3 * Span, Word (I), 0, R);
      Require (R.Code = 0);
      Ids (I) := R.Value;
   end loop;
   Send (Ids (1), CPUs, Span, R);
   Require (R.Code = Status'Pos (Denied));
   Send (Ids (1), 1, 3 * Span, R);
   Require (R.Code = 0);
   --  CPU 2 is still free. The first child is already claimed.
   Send (Ids (1), 2, Span, R);
   Require (R.Code = Status'Pos (Busy));
   --  Child 2 is still ready. Its requested CPU is occupied.
   Send (Ids (2), 1, Span, R);
   Require (R.Code = Status'Pos (Busy));
   Send (Ids (2), 2, 3 * Span, R);
   Require (R.Code = 0);
   Send (Ids (3), CPUs - 1, 3 * Span, R);
   Require (R.Code = 0);
   Latest := 0;
   Earliest := Word'Last;
   for I in Ids'Range loop
      loop
         Collect (Ids (I), R);
         exit when R.Code /= Status'Pos (Busy);
      end loop;
      Require (R.Code = 0 and R.Returned > 0 and R.Returned <= 2 * Span);
      PE := R.Value / 2 ** 56;
      Require (PE = (if I = 3 then CPUs - 1 else Word (I)));
      First := R.Value and Start_Mask;
      Earliest := Word'Min (First, Earliest);
      Latest := Word'Max (First, Latest);
      Put (" "); Put (PE);
   end loop;
   Put ("" & ASCII.LF);
   Require (Latest - Earliest < Span);
   Put ("PASS overlapping turns, exclusive claims and refunds" & ASCII.LF);
   Create (Construct, 0, 0, Span, 99, 0, R);
   Require (R.Code = 0);
   Spinner := R.Value;
   Send (Ids (1), 1, Span, R);
   Require (R.Code = Status'Pos (Denied));
   Send (Spinner, 1, Span, R);
   Require (R.Code = 0);
   loop
      Collect (Spinner, R);
      exit when R.Code /= Status'Pos (Busy);
   end loop;
   Require (R.Code = Status'Pos (Expired) and R.Returned = 0);
   Put ("PASS remote timer and stale identity after reuse" & ASCII.LF);
   return 0;
end Parallel;
