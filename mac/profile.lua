-- Only the local, already running desktop is attached to this REPL.
local commands,bridge=...
local available={}
for name in ([[
    help vsock station actors services ask accounts capabilities describe display present
    build text boot start restart kill hide surface new spaces where info show get put
    remove fork namespace bind bindings resolve fork-actor run reads inputs snapshot
    history cpus executable deposit receipt unacked ack receipt-status track-deposit
    forget-receipts balance refuel reserve give surrender ledger-epoch compact-ledger
    define fund formula undefine diff merge compact
]]):gmatch("%S+") do available[name]=true end
if os.getenv("CADET_STATION") then available.network,available.udp=true,true end
for i=#commands,1,-1 do
    local command=commands[i]
    if not available[command[1]] then table.remove(commands,i)
    elseif command[1]=="network" then
        command[3]="Show the remote Station, local actor credits and guest NIC interrupt count."
    elseif command[1]=="udp" then
        command[3]="Send 0–1472 bytes to the connected Station. Port 7000 echoes, 7001 uppercases ASCII. Use (c.udp) to collect a pending reply."
    elseif command[1]=="display" then
        command[3]="Inspect a drawing actor or omit the name to see all of them. If a funded client is paused, check (c.balance :desktop) and try (c.refuel :display :desktop 250)."
    elseif command[1]=="kill" then
        command[3]="Stop a drawing actor and keep its namespace. Use (c.kill (c.vsock)) to try automatic console recovery."
    end
end
commands[#commands+1]={"vsock","","Inspect the live console driver. (c.kill (c.vsock)) faults it during a reply. The supervisor restarts it. Repeating a kill with the old record returns :stale."}
bridge.available=available
