with Pages; use Pages;
with Services; use Services;
--  The desktop's private control endpoint. Only the issuer has the
--  dispatch right and can construct a final kernel receipt.
package Desk_Book with SPARK_Mode is
   Selector : constant Word := 16#4341_4445_5442_4F4B#;
   type Digest is array (0 .. 3) of Word;
   procedure Pin (Slot : Word; Identity : Digest) with Pre => Slot in 1 .. 3;
   procedure Open (Link_Port : in out Link; Rate, PC : Word);
   procedure Request (Link_Port : in out Link);
   procedure Check_Next (Grant : Boolean);
   procedure Issue (Slot, Id, Ticks : Word);
   procedure Settle (Slot, Left : Word);
   procedure Close;
end Desk_Book;
