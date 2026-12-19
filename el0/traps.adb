package body Traps with SPARK_Mode is
   procedure Dispatch (ESR : Word; F : in out Frame) is
   begin
      case ESR is
         when Syscall =>
            F (Action) := Resume;
            case F (Number) is
               when Echo =>
                  F (Status) := Ok;
               when others =>
                  F (Payload) := 0;
                  F (Status) := Unknown;
            end case;
         when Finish =>
            F (Action) := (if F (Payload) = Cookie then Passed else Stop);
         when others =>
            F (Action) := Stop;
      end case;
   end Dispatch;
end Traps;
