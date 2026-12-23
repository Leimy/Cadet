with Channels; use Channels;
package Programs with SPARK_Mode is
   -- One named program Space and one named fork. Parent and child
   -- revisions are never reused, even across revocation and re-grant.
   Parent : constant := 16;
   Draft : constant := 145;
   function Permitted (Owner, Granted, On_Fork : Boolean; Op : Word) return Boolean is
     (Owner or (Granted and On_Fork and (Op = Fetch or Op = Save)))
     with Post => (if not Owner and Permitted'Result then
                       Granted and On_Fork and (Op = Fetch or Op = Save));
   function Targets_Draft (P : Page; Req : Message) return Boolean is
     (P (2) /= 0 and (for all I in 0 .. 3 => P (9+I) = Req (5+I)));
   function Valid (P : Page) return Boolean is
     (P (0) < 2**63 and P (1) <= P (0) and P (2) <= P (0) and P (3) <= P (1)
      and P (4) <= 1 and P (Parent) <= 1024 and P (Draft) <= 1024);
   procedure Apply (P : in out Page; Owner : Boolean; Req : Message;
                    Reply : out Message; Changed : out Boolean)
     with Global => null, Pre => Valid (P),
       Post => Valid (P) and then
         (if not Changed then P = P'Old else P (0) = P'Old (0) + 1) and then
         (if not Owner and not Permitted (False, P'Old (4) = 1,
                  Targets_Draft (P'Old, Req), Req (0)) then
            not Changed and Reply (0) = Denied
            and (for all I in 1 .. Field'Last => Reply (I) = 0)) and then
         (if not Owner then
            P (1) = P'Old (1) and P (3) = P'Old (3) and P (4) = P'Old (4)
            and (for all I in 5 .. Draft - 1 => P (I) = P'Old (I))
            and (if Changed then Req (0) = Save and P'Old (4) = 1
                 and P'Old (2) = Req (1) and P'Old (2) /= 0));
end Programs;
