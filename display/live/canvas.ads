package Canvas with SPARK_Mode is
   type Word is mod 2 ** 64;
   subtype RGB is Word range 0 .. 16#FF_FFFF#;
   subtype Index is Positive range 1 .. 72;
   type List is array (Index) of Word;
   type Picture is record
      Commands : List;
      Count : Natural range 0 .. Index'Last;
   end record;
   procedure Clear (P : out Picture; Color : RGB);
   procedure Box (P : in out Picture; X, Y, W, H : Integer; Color : RGB)
     with Pre => X in 0 .. 383 and then Y in 0 .. 239 and then W in 1 .. 384 - X
                 and then H in 1 .. 240 - Y;
   procedure Disc (P : in out Picture; X, Y, R : Integer; Color : RGB)
     with Pre => R in 1 .. 20 and then X in R .. 384 - R and then Y in R .. 240 - R;
   function Valid (V : Word) return Boolean;

   -- The loader gives each client a startup ticket at Startup.ticket.
   -- For each client its high half never repeats within a guest session.
   Startup_Ticket : constant Word := 16#4012_0010#;
   Span : constant Word := 2**32;

   -- Each producer sees the same local addresses, backed by different pages.
   Input  : constant Word := 16#400B_0000#;
   Output : constant Word := 16#400B_1000#;
   Memory : Word with Import, Volatile, Async_Writers, Async_Readers, Effective_Writes;
   function Load (Address : Word) return Word
     with Import, Convention => C, External_Name => "acquire_word", Volatile_Function,
          Global => (Input => Memory);
   procedure Store (Address, Value : Word)
     with Import, Convention => C, External_Name => "release_word",
          Global => (In_Out => Memory), Always_Terminates;
   procedure Sleep with Import, Convention => C, External_Name => "cadet_wait",
          Global => (In_Out => Memory), Always_Terminates;
   procedure Signal (Port : Integer) with Import, Convention => C,
          External_Name => "cadet_signal", Global => (In_Out => Memory), Always_Terminates;
   procedure Publish (P : Picture; Ticket : Word) with Global => (In_Out => Memory);
end Canvas;
