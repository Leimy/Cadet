with Chain; use Chain;
with Keel;

--  Proof-only composition of the actual transition. Time is in abstract ticks.
procedure Races (Cancel_After_Inner, Reply_First : Boolean)
  with SPARK_Mode, Global => null
is
   use type Keel.Word;
   S : Context := (Idle, 0, 500);
   OK : Boolean;
begin
   Step (S, Call, 1, 5, OK);
   pragma Assert (OK and S = (Forwarding, 2, 495));
   Step (S, Call, 1, 15, OK);
   pragma Assert (OK and S = (Working, 2, 480));

   if Cancel_After_Inner or Reply_First then
      Step (S, Reply, 3, 125, OK);
      pragma Assert (OK and S = (Returning, 2, 355));
      if Reply_First then
         Step (S, Reply, 2, 3, OK);
         pragma Assert (OK and S = (Idle, 2, 352));
         Step (S, Cancel, 2, 2, OK);
         pragma Assert (not OK and S = (Idle, 2, 350));
      else
         Step (S, Cancel, 2, 3, OK);
         pragma Assert (OK and S = (Idle, 2, 352));
         Step (S, Reply, 2, 2, OK);
         pragma Assert (not OK and S = (Idle, 2, 350));
      end if;
   else
      Step (S, Cancel, 2, 125, OK);
      pragma Assert (OK and S = (Idle, 2, 355));
      Step (S, Cancel, 2, 5, OK);
      pragma Assert (not OK and S = (Idle, 2, 350));
   end if;

   Step (S, Call, 1, 1, OK);
   Step (S, Call, 1, 1, OK);
   Step (S, Cancel, 2, 1, OK);
   pragma Assert (not OK and S = (Working, 4, 347));
   Step (S, Reply, 3, 1, OK);
   pragma Assert (not OK and S = (Working, 4, 346));
   Step (S, Reply, 5, 1, OK);
   pragma Assert (OK and S = (Returning, 4, 345));
   Step (S, Reply, 2, 1, OK);
   pragma Assert (not OK and S = (Returning, 4, 344));
   Step (S, Reply, 4, 1, OK);
   pragma Assert (OK and S = (Idle, 4, 343));
end Races;
