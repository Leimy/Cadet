with Channels; use Channels;
with Virtblk;
--  The only actor granted the site's disk. Sleep between journal
--  requests. VZ uses the existing local (polled completion) mode.
procedure Web_Block (Startup : Word) with SPARK_Mode is
   pragma Unreferenced (Startup);
   Q : Virtblk.Queue;
   Request : constant Word := Up_In + IO_Offset;
   Reply : constant Word := Up_Out + IO_Offset;
   Buffer : constant Word := Virtblk.Scratch + IO_Offset;
   Done : Word := 0;
   Ticket, Op, Sector, Count, V : Word;
   Success : Boolean;
   procedure Copy (Source, Target, Sectors : Word) is
      Data : Word;
   begin
      for I in Page_Index loop
         exit when Word (I) >= Sectors * 64;
         Data := Load (Source + 32 + 8 * Word (I));
         Store (Target + 32 + 8 * Word (I), Data);
      end loop;
   end Copy;
begin
   Virtblk.Start (Q, Local => True);
   loop
      Ticket := Load (Request);
      if Ticket = Done + 1 then
         Op := Load (Request + 8);
         Sector := Load (Request + 16);
         Count := Load (Request + 24);
         if Op = Disk_Write and Count in 1 .. 5 then Copy (Request, Buffer, Count); end if;
         Virtblk.Transfer (Q, Op, Sector, Count, Success);
         if Success and Op = Disk_Read then Copy (Buffer, Reply, Count); end if;
         V := (if Success then OK else IO_Error);
         Store (Reply + 8, V);
         Done := Ticket;
         Store (Reply, Ticket);
         Signal (1);
      else
         Sleep;
      end if;
   end loop;
end Web_Block;
