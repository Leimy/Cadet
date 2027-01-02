package Web_Packets with Pure, SPARK_Mode is
   type Byte is mod 2 ** 8;
   type Serial is mod 2 ** 32;
   type Word is mod 2 ** 64;
   subtype Size is Natural range 0 .. 1514;
   subtype Half is Natural range 0 .. 65535;
   type Frame is array (0 .. 1513) of Byte;
   subtype Slot is Positive range 1 .. 8;
   --  Local IPC metadata, never part of a frame. Zero is a single
   --  message, a slot means begin, finish or abandon a split request.
   Finish : constant := Slot'Last;
   Abandon : constant := 2 * Slot'Last;
   subtype Context is Natural range 0 .. Abandon + Slot'Last;
   type Packet is record
      Tag : Context;
      N : Size;
      B : Frame;
   end record;
   Empty : constant Packet := (0, 0, (others => 0));
   function Get (B : Frame; I : Natural) return Half is
     (256 * Natural (B (I)) + Natural (B (I + 1))) with Pre => I <= 1512;
   function Read32 (B : Frame; I : Natural) return Serial is
     (Serial (Get (B, I)) * 65536 + Serial (Get (B, I + 2))) with Pre => I <= 1510;
   procedure Put (B : in out Frame; I : Natural; V : Half) with Pre => I <= 1512;
   procedure Write32 (B : in out Frame; I : Natural; V : Serial) with Pre => I <= 1510;
   function Check (B : Frame; I, N : Size; Seed : Half := 0) return Half
     with Pre => I + N <= 1514;
end Web_Packets;
