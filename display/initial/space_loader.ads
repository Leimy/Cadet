with Pages; use Pages;
with Services; use Services;
with Desk_Book;
package Space_Loader with SPARK_Mode is
   --  One accepted descriptor per channel. Word zero selects the input.
   --  The next two labels occupy six words each, then the immutable ID.
   type Choice is array (0 .. 14) of Word;
   Blank : constant Choice := (others => 0);
   --  Fixed-layout Apple test board. The owner pins an approved immutable
   --  object before this call. Never interpret ELF addresses as pointers.
   procedure Replacement (Name_Low, Name_High, Size : Word);
   procedure Storage_Entry (Ledger : Boolean; PC : out Word);
   --  Missing means intentionally absent. Any other rejection cancels
   --  the entire trial before installation or sponsorship.
   function Trial_Error (Reason, PC : Word) return Boolean is
     (PC = 0 and Reason /= 1)
     with Post => (if not Trial_Error'Result then PC /= 0 or Reason = 1);
   procedure Select_Plan;
   procedure Boot (Slot : Word; Selected : out Choice; Name : out Desk_Book.Label;
                   Owner : out Boolean; Reason, PC : out Word)
     with Pre => Slot <= 7,
          Post => (if PC /= 0 then Reason = 0 and Selected (0) <= 3);
   procedure Fetch (Port : in out Link; Slot : Word; Fresh, Vacant : Boolean;
                    Accepted : in out Choice; PC : out Word)
     with Pre => Slot in 1 .. 3,
          Post => (if PC = 0 or not Fresh then Accepted = Accepted'Old)
            and (if PC /= 0 then Vacant and Accepted (0) <= 3);
end Space_Loader;
