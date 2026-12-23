package Channels with SPARK_Mode is
   type Word is mod 2 ** 64;
   -- Same virtual addresses in every root. Every page has one writer.
   Down_In   : constant Word := 16#400B_0000#;
   Down_Out  : constant Word := 16#400B_1000#;
   Up_Out    : constant Word := 16#400B_2000#;
   Up_In     : constant Word := 16#400B_3000#;
   IO_Offset : constant Word := 1280;
   Disk_Read : constant Word := 0;
   Disk_Write : constant Word := 1;
   Flush : constant Word := 4;
   subtype Page_Index is Integer range 0 .. 319;
   type Page is array (Page_Index) of Word;

   -- A request is op, revision, start, delete count, byte length,
   -- two 32-byte names and 1024 bytes of code. Last word is reserved.
   subtype Field is Integer range 0 .. 141;
   type Message is array (Field) of Word;
   Create : constant Word := 1;
   Fork : constant Word := 2;
   Fetch : constant Word := 3;
   Save : constant Word := 4;
   Publish : constant Word := 5;
   Authorize : constant Word := 6;
   Revoke : constant Word := 7;
   Splice : constant Word := 8;
   OK : constant Word := 0;
   Denied : constant Word := 1;
   Missing : constant Word := 2;
   Stale : constant Word := 3;
   Conflict : constant Word := 4;
   Exists : constant Word := 5;
   Invalid : constant Word := 6;
   IO_Error : constant Word := 7;
   Damaged : constant Word := 8;

   Bus : Word with Import, Volatile, Async_Writers, Async_Readers, Effective_Writes;
   function Load (Address : Word) return Word
     with Import, Convention => C, External_Name => "acquire_word", Volatile_Function,
          Global => (Input => Bus);
   procedure Store (Address, Value : Word)
     with Import, Convention => C, External_Name => "release_word",
          Global => (In_Out => Bus), Always_Terminates;
   procedure Sleep with Import, Convention => C, External_Name => "cadet_wait",
          Global => (In_Out => Bus), Always_Terminates;
   procedure Signal (Port : Integer) with Import, Convention => C,
          External_Name => "cadet_signal", Global => (In_Out => Bus), Always_Terminates;
   procedure Read (Address : Word; M : out Message) with Global => (Input => Bus);
   procedure Write (Address : Word; M : Message) with Global => (In_Out => Bus);
   procedure Send (Address, Ticket : Word; M : Message; Port : Integer)
     with Global => (In_Out => Bus);
   procedure Await (Address, Ticket : Word) with Global => (In_Out => Bus);
   procedure Reset (M : out Message; Status : Word)
     with Post => M (0) = Status and then (for all I in 1 .. Field'Last => M (I) = 0);
end Channels;
