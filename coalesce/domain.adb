package body Domain with SPARK_Mode is
   function Pending (S, Target : Word) return Word is
     (if Target = 0 or Target /= Notice (S) then 0 else 1);

   function Change (S, Op, Id, Seen : Word) return Word is
      W : Word := S;
      Flag : constant Word := Bit (Id);
   begin
      if Version (S) = 2 ** 24 - 1 then return 0; end if;
      case Op is
         when Post_Call =>
            if Flag = 0 or (S and Flag) /= 0 then return 0; end if;
            W := W or Flag;
         when Cancel =>
            if (S and Flag) = 0 or Id = Owner (S) then return 0; end if;
            W := W and not Flag;
            -- Retarget an undelivered notification when a later execution
            -- also needs a refresh. The existing SGI suffices in that case.
            if Active (S) then
               W := (W and not (65535 * Bell)) or (Epoch (S) * Bell);
            end if;
         when Commit =>
            if Active (S) or Seen /= Version (S) or Epoch (S) = 65535
            then return 0; end if;
            if Id /= 4 then
               if (S and Flag) = 0 or (Owner (S) /= 0 and Owner (S) /= Id)
               then return 0; end if;
               W := W or (Id * 8);
            end if;
            W := (W + Slice) or Running;
         when Pause =>
            if not Active (S) then return 0; end if;
            W := W and not Running;
         when Reply =>
            if not Active (S) or Owner (S) /= Id or Flag = 0 then return 0; end if;
            W := W and not (Running or 24 or Flag);
         when Drain =>
            if Notice (S) = 0 then return 0; end if;
            W := W and not (65535 * Bell);
            if Notice (S) = Epoch (S) then W := W and not Running; end if;
         when others => return 0;
      end case;
      return W + Revision;
   end Change;
end Domain;
