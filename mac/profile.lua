-- Only the local, already running desktop is attached to this REPL.
local commands,bridge,api=...
local now=monotonic_ns
monotonic_ns=nil
local available={}
for name in ([[
    help measure vsock station actors services ask accounts capabilities describe display present
    build text boot start restart kill hide surface new spaces where info show get put
    remove fork namespace bind bindings resolve fork-actor run reads inputs snapshot
    history cpus executable deposit receipt unacked ack receipt-status track-deposit
    forget-receipts balance refuel reserve give surrender ledger-epoch compact-ledger
    define fund recompute formula undefine diff merge compact
]]):gmatch("%S+") do available[name]=true end
if os.getenv("CADET_STATION") then available.network,available.udp=true,not os.getenv("CADET_IMAGE_ID") end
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
commands[#commands+1]={"sphere"," :moon 2650 8450 0 1536 :lagoon","Create a sphere Space. Supply x y z radius and ice, brass or lagoon. Link with (c.put :draft :object-moon :moon) and render draft in Raytrace Orbit."}
commands[#commands+1]={"document"," :open :main","Inspect the same versioned rows as Spaces → Open. Use (c.document :example) to create a sample quote and price list. Each example makes new saved Spaces."}
commands[#commands+1]={"measure","","Time 101 warm (c.display) calls, including the controller, vsock and guest. Reports microseconds."}
function api.measure()
    local samples={}
    local warm=api.display()
    for i=1,101 do
        local start=now()
        local report=api.display()
        samples[i]=(now()-start)/1000
        assert(report.boot==warm.boot and report.status=="ok","desktop unavailable")
    end
    table.sort(samples)
    return {calls=#samples,cpus=warm.cpus,median_us=samples[51],p95_us=samples[96]}
end
bridge.available=available
