package body Web_Channels with SPARK_Mode is
   --  Publish with release ordering.
   procedure Store (Addr, V : Word) with Import, Convention => C, External_Name => "release_word",
     Global => (In_Out => Environment), Always_Terminates;
   procedure Wait with Import, Convention => C, External_Name => "cadet_wait",
     Global => (In_Out => Environment), Always_Terminates => False;
   procedure Notify (Port : Word) with Import, Convention => C, External_Name => "cadet_signal",
     Global => (In_Out => Environment), Always_Terminates;
   function Cell (Page, Seq : Word) return Word is
     (16#400B_0000# + Page * 4096 + ((Seq - 1) mod 2) * 1536);

   procedure Take (Page, Seq : Word; P : out Packet) is
      A : constant Word := Cell (Page, Seq);
      V : Word;
   begin
      P := Empty;
      loop
         V := Load (A);
         exit when V = Seq;
         Wait;
      end loop;
      V := Load (A + 8);
      if V mod 256 /= 1 or V / 256 mod 2 ** 24 > Word (Context'Last)
        or V / 2 ** 32 > 1514 then return; end if;
      P.Tag := Context (V / 256 mod 2 ** 24);
      P.N := Size (V / 2 ** 32);
      for I in 0 .. P.N - 1 loop
         if I mod 8 = 0 then V := Load (A + 16 + Word (I)); end if;
         P.B (I) := Byte (V mod 256);
         V := V / 256;
      end loop;
   end Take;

   procedure Send (Page, Seq : Word; P : Packet) is
      A : constant Word := Cell (Page, Seq);
      V : Word := 0;
   begin
      Store (A + 8, (if P.N = 0 and P.Tag = 0 then 5
                    else 1 + Word (P.Tag) * 256 + Word (P.N) * 2 ** 32));
      for I in 0 .. P.N - 1 loop
         V := V or Word (P.B (I)) * 2 ** (8 * (I mod 8));
         if I mod 8 = 7 or I + 1 = P.N then
            Store (A + 16 + Word (I / 8) * 8, V);
            V := 0;
         end if;
      end loop;
      Store (A, Seq);
      Notify (if Page = 2 then 1 else 0);
   end Send;

   Mail : constant Word := 16#400B_2000#;
   Receipt : constant Word := 16#400B_3000#;

   procedure Next (Seq, Console : in out Word; Update : out Boolean; P : out Packet) is
      V : Word;
   begin
      loop
         V := Load (Mail);
         if V > Console then
            Console := V;
            Update := True;
            P := Empty;
            V := Load (Mail + 8);
            if V in 1 .. 1472 then
               P.N := Size (V);
               for I in 0 .. P.N - 1 loop
                  if I mod 8 = 0 then V := Load (Mail + 16 + Word (I)); end if;
                  P.B (I) := Byte (V mod 256);
                  V := V / 256;
               end loop;
            end if;
            return;
         end if;
         V := Load (Cell (0, Seq + 1));
         exit when V = Seq + 1;
         Wait;
      end loop;
      Update := False;
      Seq := Seq + 1;
      Take (0, Seq, P);
   end Next;

   procedure Acknowledge (Console, Revision : Word) is
   begin
      Store (Receipt + 8, Revision);
      Store (Receipt, Console);
   end Acknowledge;

   procedure Receive (Seq : Word; P : out Packet) is
   begin
      Take (0, Seq, P);
   end Receive;
   procedure Reply (Seq : Word; P : Packet) is
   begin
      Send (1, Seq, P);
   end Reply;
   procedure Ask (Seq : in out Word; P : in out Packet) is
   begin
      Seq := Seq + 1;
      Send (2, Seq, P);
      Take (3, Seq, P);
   end Ask;
end Web_Channels;
