with Pages; use Pages;
with Services; use Services;
--  The desktop's private control endpoint. Only the issuer has the
--  dispatch right and can construct a final kernel receipt.
package Desk_Book with SPARK_Mode is
   Selector : constant Word := 16#4341_4445_5442_4F4B#;
   type Digest is array (0 .. 3) of Word;
   procedure Pin (Slot : Word; Identity : Digest) with Pre => Slot in 0 .. 7;
   type Label is array (0 .. 5) of Word;
   function Boot_Limit (Slot, Mode : Word; Owner : Boolean; Id : Word) return Word is
     (if not Owner or Id = 0 or Slot > 3 or Mode not in 20 | 50 | 150 then 0
      elsif Slot = 0 then 250 elsif Slot = 2 then Mode else 50)
     with Post => (if Boot_Limit'Result /= 0 then
                     Owner and Id /= 0 and Slot <= 3 and Mode in 20 | 50 | 150
                     and Boot_Limit'Result <= 250
                     and (if Slot = 3 then Boot_Limit'Result <= 50));
   procedure Start (Slot, Id, Boot, Limit : Word; Name : Label; Ticks, Attempt : out Word)
     with Pre => Slot <= 3 and Limit in 1 .. 250 and Boot /= 0 and Id /= 0,
          Post => (Ticks = 0) = (Attempt = 0);
   procedure Open (Link_Port : in out Link; Rate, PC : Word);
   procedure Request (Link_Port : in out Link);
   procedure Check_Next (Grant : Boolean);
   procedure Issue (Slot, Id, Ticks : Word);
   procedure Settle (Slot, Left : Word);
   procedure Close;
end Desk_Book;
