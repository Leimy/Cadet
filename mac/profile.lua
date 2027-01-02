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
local lab=os.getenv("CADET_WARM_DIR")
if lab and not os.getenv("CADET_STATION") then
    local function install(space,number)
        assert(math.type(number)=="integer" and number>=1 and number<=255,"choose a checked build 1..255")
        assert(api.get(space,"arch")=="aarch64" and api.get(space,"board")=="keel-live-1","wrong kernel board")
        return api.executable(space,"aarch64",lab.."/"..number.."/boot.elf")
    end
    api.new("keel")
    api.put("keel","arch","aarch64")
    api.put("keel","board","keel-live-1")
    local original=install("keel",1)
    local running={space="keel",object=original,image=1}
    local last
    local builds={[original]=1}
    local function switch(name,object)
        assert(type(object)=="string" and object:match("^elf%-%w%w%w%w%w%w$"),"missing kernel ELF")
        local before=api.display()
        local number=assert(builds[object],"use (c.kernel :mine 5) to import a checked kernel")
        local line=bridge.desktop(("upgrade %s %s %d\n"):format(before.boot,object,number))
        local status,epoch,image,pid,boot=line:match("^(%a+) (%d+) (%d+) (%d+) (b%x+)\n$")
        assert(status,"kernel did not match a checked desktop build")
        if status=="accepted" then
            last,running=running,{space=name,object=object,image=tonumber(image)}
        end
        assert(running.image==tonumber(image) and tonumber(pid)==before.pid and before.boot~=boot)
        return {status=status,epoch=tonumber(epoch),image=running.image,space=running.space,
                object=running.object,pid=before.pid,boot=boot}
    end
    function api.kernel(name,number)
        assert(name~="keel" and api.info(name).parent,"fork :keel first")
        local object=install(name,number)
        builds[object]=number
        return object
    end
    function api.upgrade(name)
        assert(api.get(name,"board")=="keel-live-1" and api.get(name,"arch")=="aarch64","wrong kernel board")
        return switch(name,api.get(name,"elf-aarch64"))
    end
    function api.rollback()
        assert(last,"no previous image")
        return switch(last.space,last.object)
    end
    available.kernel,available.upgrade,available.rollback=true,true,true
    commands[#commands+1]={"kernel"," :mine 5","Import the checked local build into a kernel fork on the guest disk."}
    commands[#commands+1]={"upgrade"," :mine","Restart Keel and the desktop actors in this VM. Keep this Fennel session."}
    commands[#commands+1]={"rollback","","Boot the previous accepted object, even if its Space changed."}
end
bridge.available=available
