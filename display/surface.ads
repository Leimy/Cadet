with Registers; use Registers;
package Surface with SPARK_Mode is
   Width  : constant := 384;
   Height : constant := 240;
   -- The passive service derives the position entirely from the IPC
   -- ticket. A painter can supply pixel values, never a path or address.
   subtype Ticket_No is Word range 1 .. Width * Height / 2;
   function Row (Ticket : Ticket_No) return Word is
     ((Ticket - 1) / (Width / 2))
     with Post => Row'Result < Height;
   function Column (Ticket : Ticket_No) return Word is
     (((Ticket - 1) mod (Width / 2)) * 2)
     with Post => Column'Result + 1 < Width and Column'Result mod 2 = 0;
   procedure Serve (Pair, Ticket : Word)
     with Export, Convention => C, External_Name => "serve", No_Return;
end Surface;
