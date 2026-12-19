with Layout; use Layout;
with Keel; use Keel;

--  Fixed tables for two actors and one endpoint. Zero means absent or retired.
package Authority with SPARK_Mode, Preelaborate,
   Initial_Condition =>
     (Valid_History (Grants)
      and (for all I in Slot =>
        Can_Call (Grants, I) = (I = 1)
        and not Grants.Caller (I).May_Give and not Grants.Caller (I).May_Revoke
        and (if I /= 1 then Grants.Caller (I) = Empty)
        and (if I not in Grant_Slot | Control_Slot then Grants.Service (I) = Empty)
        and Can_Give (Grants, I, Receive_Slot) = (I = Grant_Slot)
        and Can_Revoke (Grants, I) = (I = Control_Slot))
      and not Grants.Service (Control_Slot).May_Call and not Grants.Service (Control_Slot).May_Give
      and Grants.Service (Control_Slot).Group = Grants.Service (Grant_Slot).Group
      and Grants.Caller (1).Group /= Grants.Service (Control_Slot).Group)
is
   subtype Slot is Word range 1 .. Capacity;
   subtype Gate is Word range 1 .. 8;
   type Handle is record
      Group : Gate;
      Seen : Word;
      May_Call, May_Give, May_Revoke : Boolean;
   end record;
   Empty : constant Handle := (1, 0, False, False, False);
   type Slots is array (Slot) of Handle;
   type Epochs is array (Gate) of Word;
   type Table is record
      Caller, Service : Slots;
      Current : Epochs;
   end record;
   --  Trusted initial image. Numbers alone confer no rights.
   --  The control slot holds a one-shot control handle for group 2.
   Grants : Table :=
     (Caller => (1 => (1, 1, True, False, False),
                 others => (1, 0, False, False, False)),
      Service => (Grant_Slot => (2, 1, True, True, False),
                  Control_Slot => (2, 1, False, False, True),
                  others => (1, 0, False, False, False)),
      Current => (1 | 2 => 1, others => 0));

   function Can_Revoke (T : Table; Source : Word) return Boolean is
     (Source in Slot and then T.Service (Source).May_Revoke
      and then T.Service (Source).Seen /= 0
      and then T.Service (Source).Seen = T.Current (T.Service (Source).Group));

   function Live (T : Table; H : Handle) return Boolean is
     (H.May_Call and then H.Seen /= 0 and then T.Current (H.Group) = H.Seen)
     with Inline;
   function Can_Call (T : Table; Selector : Word) return Boolean is
     (Selector in Slot and then Live (T, T.Caller (Selector)))
     with Inline;
   function Can_Give (T : Table; Source, Dest : Word) return Boolean is
     (Source in Slot and then Dest in Slot and then T.Caller (Dest) = Empty
      and then T.Service (Source).May_Give and then Live (T, T.Service (Source)));

   --  A handle cannot have been issued in a future epoch. Zero retires the
   --  group permanently. This is the invariant needed to exclude resurrection.
   function Issued (T : Table; H : Handle) return Boolean is
     (T.Current (H.Group) = 0 or H.Seen <= T.Current (H.Group));
   function Valid_History (T : Table) return Boolean is
     (for all I in Slot => Issued (T, T.Caller (I)) and Issued (T, T.Service (I)));

   procedure Give (T : in out Table; Source, Dest : Slot)
     with Global => null, Pre => Can_Give (T, Source, Dest),
       Post => T.Current = T'Old.Current and T.Service = T'Old.Service
         and T.Caller (Dest) = (T.Service (Source).Group, T.Service (Source).Seen, True, False, False)
         and Can_Call (T, Dest)
         and (if Valid_History (T'Old) then Valid_History (T))
         and (for all I in Slot => (if I /= Dest then T.Caller (I) = T'Old.Caller (I)));

   procedure Revoke (T : in out Table; Source : Slot)
     with Global => null, Pre => Can_Revoke (T, Source),
       Post => not Can_Revoke (T, Source)
         and T.Caller = T'Old.Caller and T.Service = T'Old.Service
         and (declare
                 G : constant Gate := T.Service (Source).Group;
              begin
                 T.Current (G) = (if T'Old.Current (G) = Word'Last then 0
                                 else T'Old.Current (G) + 1)
                 and (for all I in Gate =>
                   (if I /= G then T.Current (I) = T'Old.Current (I)))
                 and (if Valid_History (T'Old) then Valid_History (T)
                   and (for all I in Slot =>
                     Can_Call (T, I) = (Can_Call (T'Old, I) and T'Old.Caller (I).Group /= G)
                     and Live (T, T.Service (I)) =
                       (Live (T'Old, T'Old.Service (I)) and T'Old.Service (I).Group /= G))));
end Authority;
