with Pages;
package Grants with Pure, SPARK_Mode is
   subtype Word is Pages.Word;
   use type Word;

   --  Only the caller's saved grant supplies authority. Numbers carried in
   --  a request select a right and describe what the caller wants to give.
   Construct : constant Word := 1;
   Console   : constant Word := 2;
   subtype Rights is Word range 0 .. Construct + Console;
   subtype Ticks is Word range 0 .. 2 ** 31 - 1;
   subtype Slot is Word range 0 .. 7;
   type Grant is record
      Mask : Rights;
      Free : Slot;  -- uncommitted context reservations
      Left : Ticks;
   end record;
   Empty : constant Grant := (0, 0, 0);

   type Request is record
      Handle, Mask, Spare, Amount : Word;
   end record;
   type Status is (OK, Denied, No_Space, No_Time, Expired, Fault, Paused, Busy);

   --  An identity is never reused during a boot. A selector by itself is
   --  not authority. Only the owner may transfer a turn to another child.
   type Access_Rule is record
      Owner, Runner : Word;
   end record;
   function May_Run (Rule : Access_Rule; Who : Word) return Boolean is
     (Who /= 0 and (Who = Rule.Owner or Who = Rule.Runner));

   procedure Assign (Rule : in out Access_Rule; Who, Recipient, Recipient_Owner : Word;
                     Reply : out Status)
     with Global => null,
       Post => (Reply = OK) =
          (Who /= 0 and Who = Rule'Old.Owner
           and (Recipient = 0 or Recipient_Owner = Who))
         and Rule.Owner = Rule'Old.Owner
         and (if Reply = OK then Rule.Runner = Recipient
              else Rule = Rule'Old);

   function Check (Parent : Grant; R : Request) return Status is
     (if R.Handle /= Construct or (Parent.Mask and Construct) = 0
        or (R.Mask and Parent.Mask) /= R.Mask then Denied
      elsif R.Spare >= Parent.Free then No_Space
      elsif R.Amount = 0 or R.Amount >= Parent.Left then No_Time
      else OK);

   --  Reserve capacity and ticks now. Running the child is independent.
   procedure Split (Parent : in out Grant; R : Request;
                    Child : out Grant; Reply : out Status)
     with Global => null,
       Post => Reply = Check (Parent'Old, R) and then
         (if Reply = OK then
             Parent.Mask = Parent'Old.Mask and Child.Mask = R.Mask
             and (Child.Mask and Parent.Mask) = Child.Mask
             and Child.Free = R.Spare
             and Parent.Free + Child.Free + 1 = Parent'Old.Free
             and Child.Left = R.Amount and Child.Left > 0 and Parent.Left > 0
             and Parent.Left + Child.Left = Parent'Old.Left
          else Parent = Parent'Old and Child = Empty);

   procedure Charge (G : in out Grant; Elapsed : Word)
     with Global => null,
       Post => G.Mask = G'Old.Mask and G.Free = G'Old.Free
         and G.Left = G'Old.Left - Word'Min (Elapsed, G'Old.Left);

   procedure Reclaim (Parent, Child : in out Grant)
     with Global => null,
       Pre => Parent.Free + Child.Free + 1 <= Slot'Last
         and Parent.Left + Child.Left <= Ticks'Last,
       Post => Child = Empty and Parent.Mask = Parent'Old.Mask
         and Parent.Left = Parent'Old.Left + Child'Old.Left
         and Parent.Free = Parent'Old.Free + Child'Old.Free + 1;
end Grants;
