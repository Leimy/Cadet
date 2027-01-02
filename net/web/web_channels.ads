with Web_Packets; use Web_Packets;
package Web_Channels with SPARK_Mode is
   --  External state includes shared pages, device registers and SVCs.
   Environment : Word with Import, Volatile, Async_Readers, Async_Writers, Effective_Writes;
   --  Match net/channel.h. A zero-size reply completes a dropped frame.
   procedure Receive (Seq : Word; P : out Packet);
   --  Only the application has these snapshot and receipt mappings.
   procedure Next (Seq, Console : in out Word; Update : out Boolean; P : out Packet);
   procedure Acknowledge (Console, Revision : Word);
   procedure Reply (Seq : Word; P : Packet);
   procedure Ask (Seq : in out Word; P : in out Packet)
     with Post => Seq = Seq'Old + 1;
   function Counter return Word with Import, Convention => C,
     Volatile_Function, Global => (Input => Environment), External_Name => "web_counter";
   function Load (Addr : Word) return Word with Import, Convention => C,
     Volatile_Function, Global => (Input => Environment), External_Name => "acquire_word";
end Web_Channels;
