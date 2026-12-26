-- Only the local, already running desktop is attached to this REPL.
local commands,bridge=...
local available={}
for name in ([[
    help station actors services ask accounts capabilities describe display present
    build text boot start restart kill hide surface new spaces where info show get put
    remove fork namespace bind bindings resolve fork-actor run reads inputs snapshot
    history cpus executable deposit receipt unacked ack receipt-status track-deposit
    forget-receipts balance refuel reserve give surrender ledger-epoch compact-ledger
    define fund formula undefine diff merge compact
]]):gmatch("%S+") do available[name]=true end
for i=#commands,1,-1 do
    if not available[commands[i][1]] then table.remove(commands,i) end
end
bridge.available=available
