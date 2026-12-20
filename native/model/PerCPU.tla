------------------------------ MODULE PerCPU ------------------------------
EXTENDS Naturals
\* One pending turn per CPU. A service can stay inside a decision while
\* peers enter, finish and dispatch. Any primary can miss its deadline.
CONSTANTS SharedGate, Spill, PeerDebit
CPUs == 0..3
VARIABLES phase, failed, backup, paid
vars == <<phase,failed,backup,paid>>

Init ==
  /\ phase = [c \in CPUs |-> "ready"]
  /\ failed = {}
  /\ backup = {}
  /\ paid = {}

Available(c) == ~SharedGate \/ (\A j \in CPUs : phase[j] # "inside")
Enter(c) ==
  /\ phase[c] = "ready" /\ Available(c)
  /\ phase' = [phase EXCEPT ![c] = "inside"]
  /\ UNCHANGED <<failed,backup,paid>>

Miss(c) ==
  /\ phase[c] = "inside" /\ c \notin backup
  /\ phase' = [phase EXCEPT ![c] = "ready"]
  /\ failed' = failed \cup {c}
  /\ backup' = IF Spill THEN CPUs ELSE backup \cup {c}
  /\ paid' = paid \cup {<<(IF PeerDebit THEN (c+1)%4 ELSE c),FALSE>>}

Reply(c) ==
  /\ phase[c] = "inside"
  /\ phase' = [phase EXCEPT ![c] = "chosen"]
  /\ paid' = paid \cup {<<c,c \in backup>>}
  /\ UNCHANGED <<failed,backup>>

Run(c) ==
  /\ phase[c] = "chosen"
  /\ phase' = [phase EXCEPT ![c] = "done"]
  /\ UNCHANGED <<failed,backup,paid>>

Next == \E c \in CPUs : Enter(c) \/ Miss(c) \/ Reply(c) \/ Run(c)
Spec == Init /\ [][Next]_vars /\ WF_vars(Next)
Independent == \A c \in CPUs : phase[c] = "ready" => ENABLED Enter(c)
Local == backup = failed
Charged == paid = ( {<<c,FALSE>> : c \in failed} \cup
                    {<<c,c \in backup>> : c \in {j \in CPUs : phase[j] \in {"chosen","done"}}} )
Complete == <>(\A c \in CPUs : phase[c] = "done")
============================================================================
