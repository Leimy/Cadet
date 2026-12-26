with Desktop_Ports; use Desktop_Ports;
package body Network with SPARK_Mode is
   procedure Open (Serial : in out Link; Rate, Count : Word; With_Desktop, With_Volume : Boolean) is
   begin
      Require (With_Desktop and not With_Volume);
   end Open;

   procedure Read_Command (Serial : in out Link; Msg : out Message) is
      Byte : Word;
   begin
      loop
         Msg := (others => 0);
         for W of Msg loop
            for I in 0 .. 7 loop
               Receive (Serial, Byte);
               W := W or Byte * 2 ** (8 * I);
            end loop;
         end loop;
         exit when Msg (0) /= 16#4341_4445_5456_534B#;
         --  Private owner control link. A delayed kill names the old
         --  execution and cannot interrupt its successor.
         if Msg (1) = Serial.Id and Serial.Generation < 16_383 then
            Serial.Interrupt_Next := 1;
         end if;
         Send (Serial, Serial.Id);
         Flush (Serial);
         Send (Serial, Serial.Id);
         Send (Serial, Serial.Generation + 1);
         Flush (Serial);
      end loop;
   end Read_Command;

   procedure Execute (Serial : in out Link; Msg : Message) is
   begin
      Fail; -- no Ethernet endpoint in the local configuration
   end Execute;
   procedure Close (Serial : in out Link) is null;
end Network;
