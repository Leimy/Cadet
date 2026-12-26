-- Names describe authority already held. Only the owner enumerates a
-- collection, probes its attached profiles or asks a ledger for a directory.
local api,caller,bridge,actorOf,exists,commands=...
local function names(set)
    local out={}
    for k in pairs(set) do out[#out+1]=k end
    table.sort(out)
    return out
end

local function subject(actor)
    local me=caller()
    if actor==nil then return me end
    -- Check authority before looking for the requested namespace.
    assert(me=="user" or actor==me,"only the owner can inspect another actor")
    if me=="user" then
        assert(exists(api.namespace(actor)),"no saved namespace. Use cadet.describe for guest roles")
    end
    return actor
end

-- Build fresh descriptions, never return a path, peer or bearer ticket.
local function capabilities(actor)
    local out={}
    for slot,b in pairs(api.bindings(actor)) do
        if type(b)=="string" then
            out[slot]={kind=actorOf(b) and "namespace" or "space",target=b,
                       rights={read=true,write=not bridge.liveSpaces[b]}}
        elseif b.kind=="ledger" then
            out[slot]={kind="ledger",ledger=b.ledger,sponsor=b.sponsor,rights=b.rights,
                       max_ms=b.max_ms,recipient=b.recipient=="self" and actor or b.recipient}
        else
            out[slot]={kind="route",worker=b.worker,slot=b.slot,targets=b.targets,
                       rights={redirect=true}}
        end
    end
    return out
end
function api.capabilities(actor) return capabilities(subject(actor)) end

local function accounts(actor,ledger)
    if not ledger then return {} end
    -- Authority to address a payer reveals its name even before funding.
    -- It conveys neither the directory nor proof the account exists.
    if actor~="user" then return ledger.sponsor and {ledger.sponsor} or {} end
    if ledger.ledger=="sql" then return bridge.grants.accounts() end
    return bridge.accounts()
end
function api.accounts(actor)
    actor=subject(actor)
    return accounts(actor,capabilities(actor).ledger)
end

-- Profile role names belong to the guest interface. They can coincide
-- with saved actor names, account names, services and local slots.
local profiles={
    sql={
        sqlite={"Runs application SQL queries.","refuel"},
        driver={"Forwards application block I/O to the VirtIO hub.","refuel"},
        hub={"Owns the VirtIO block device. Paid by the machine.","observe"},
        ledger={"Keeps the private SQLite sponsor ledger. Paid by the machine.","observe"}},
    disk={
        driver={"Handles VirtIO block operations for program storage.","refuel"},
        editor={"Edits the authorized program fork.","refuel"},
        volume={"Stores program revisions and enforces publication rights.","refuel"}},
    display={
        display={"Composes drawing surfaces.","refuel"}},
    network={
        nic={"Drives the virtual network interface.","refuel"},
        ipv4={"Processes IPv4 packets.","refuel"},
        udp={"Processes UDP datagrams.","refuel"},
        application={"Handles application datagrams.","refuel"}}
}
local services={
    painter={"Render one SPARK frame on Keel with Apple Virtualization.","cadet.draw"},
    spaces={"Open the Spaces visible to this actor.","cadet.spaces"},
    ledger={"Use the bound CPU ledger within the listed rights.","cadet.accounts"},
    sql={"Send application SQL to the guest.","cadet.sql.status"},
    disk={"Edit and publish guest program Spaces.","cadet.disk.status"},
    display={"Inspect the live drawing surfaces.","cadet.display"},
    compiler={"Build a trusted Ada drawing program on the Mac from a Space.","cadet.build"},
    network={"Inspect the native network stack.","cadet.network"},
    routing={"Choose an approved work destination through a routing slot.","cadet.run"},
    native={"Dispatch native programs.","cadet.spawn"},
    lua={"Run a formula on the connected guest.","cadet.submit"}
}

local function directory(actor)
    local caps=capabilities(actor)
    local actors,available,spaces={},{},{}
    local function role(name,source,access,purpose)
        local roles=actors[name] or {}
        actors[name]=roles
        roles[source]={kind="actor",source=source,access=access,purpose=purpose}
        return roles[source]
    end
    local function service(name)
        local spec=services[name]
        local entry={kind="service",purpose=spec[1],command=spec[2]}
        available[name]=entry
        return entry
    end
    if actor=="user" then
        for _,space in ipairs(api.spaces()) do
            spaces[space]=true
            local who=actorOf(space)
            if who then
                local entry=role(who,"namespace","inspect","Saved actor namespace.")
                entry.namespace=space
            end
        end
        local function profile(name,retired)
            if not name then return end
            service(name)
            for who,spec in pairs(profiles[name] or {}) do
                local entry=role(who,name,spec[2],spec[1])
                if retired and who=="sqlite" then
                    entry.state,entry.access="retired","observe"
                end
            end
        end
        profile(bridge.diskProfile())
        local connection=bridge.connection()
        profile(connection)
        if connection=="native" and not os.getenv("CADET_NO_NIC_FIXTURE") then profile("network") end
        if os.getenv("CADET_STUDIO") then
            if caps.compiler and caps.compiler.target=="gnat" then service("compiler").space="gnat" end
            service("painter")
        end
        if os.getenv("CADET_LIVE") then
            profile("display")
            if not os.getenv("CADET_VZ") or os.getenv("CADET_STATION") then profile("network") end
            if caps.compiler and caps.compiler.target=="gnat" then service("compiler").space="gnat" end
            for who,retired in pairs(bridge.retiredViews) do
                local entry=role(who,"display","refuel","Drawing actor. Read its offer with (c.get :station :"..who..").")
                if retired then entry.state,entry.access="retired","restart" end
            end
        end
    else
        role(actor,"namespace","self","Your own saved namespace.")
        for _,cap in pairs(caps) do
            if cap.kind=="space" or cap.kind=="namespace" then
                spaces[cap.target]=true
                local other=actorOf(cap.target)
                if other then role(other,"mount","read-write","Mounted namespace.") end
            elseif cap.kind=="route" then
                service("routing")
                role(cap.worker,"route","redirect","May redirect one slot to approved targets.")
            elseif cap.recipient and cap.recipient~=actor and cap.rights.spend then
                role(cap.recipient,"grant","sponsor","May fund this recipient within the ledger grant.")
            end
        end
    end
    if caps.ledger and caps.ledger.rights.balance then spaces[bridge.ledgerMount]=true end
    if next(spaces) then service("spaces") end
    if caps.ledger then
        local entry=service("ledger")
        entry.ledger,entry.rights=caps.ledger.ledger,caps.ledger.rights
        if actor=="user" and entry.ledger=="sql" then
            entry.state=available.sql and "open" or "closed"
        end
    end
    return {actors=actors,services=available,spaces=spaces,caps=caps}
end
function api.actors(actor) return names(directory(subject(actor)).actors) end
-- A live actor and a saved namespace may share a name. Only the desktop
-- owner can address the live clients. Hosted callbacks stay in their view.
local function live(actor)
    return caller()=="user" and os.getenv("CADET_LIVE") and
           bridge.retiredViews[actor]~=nil
end
function api.services(actor)
    if live(actor) then return names(bridge.inspect(actor)) end
    return names(directory(subject(actor)).services)
end
-- A Station describes this caller's view. An overview asks a live
-- client once, so names and purposes come from a single snapshot.
function api.station(actor)
    local guest=live(actor)
    local entries,view
    if guest then
        entries=bridge.inspect(actor)
        view={source="guest",actor=actor,services={}}
    else
        actor=subject(actor)
        local d=directory(actor)
        entries=d.services
        view={source="host",actor=actor,services={},actors=names(d.actors)}
        if entries.ledger and entries.ledger.state=="closed" then
            view.ledger="closed"
        else
            local ok,list=pcall(accounts,actor,d.caps.ledger)
            if ok then view.accounts=list else view.ledger="unavailable" end
        end
    end
    for key,entry in pairs(entries) do view.services[key]=entry.purpose end
    if guest then
        local first=names(entries)[1]
        if first then view.example=entries[first].example end
    elseif actor=="user" then
        if bridge.liveSpaces.station then
            local ok,rows=pcall(api.show,"station")
            if ok then view.publications=rows else view.publications="unavailable" end
            view.example="(c.show :station)"
        else
            view.example="(c.describe :work)"
        end
    end
    return view
end
function api.describe(name,actor)
    assert(type(name)=="string","expected a name")
    if live(actor) then
        local item=bridge.inspect(actor,name)[name]
        return item and {item}
    end
    actor=subject(actor)
    local d=directory(actor)
    local out={}
    local function add(r)
        if r then r.name=name; out[#out+1]=r end
    end
    local roles=d.actors[name] or {}
    for _,source in ipairs(names(roles)) do add(roles[source]) end
    add(d.services[name])
    if d.caps[name] then add({kind="binding",capability=d.caps[name]}) end
    if d.spaces[name] then
        local r={kind="space"}
        if name==bridge.ledgerMount then
            r.source=d.caps.ledger.ledger~="host" and "guest" or "host"
            r.access,r.example="balance","(c.show :"..name..")"
            r.purpose="Sponsor balances and generations. Deposit and spend require separate rights."
        elseif bridge.liveSpaces[name] then
            r.source,r.access,r.example="guest","read","(c.show :"..name..")"
            r.purpose=name=="station" and "Descriptions from live providers." or "Their latest published results."
        elseif os.getenv("CADET_LIVE") and exists(name) then
            r.source,r.lifetime="guest","persistent"
            r.purpose=actorOf(name) and "Saved actor bindings." or "Saved on the desktop guest volume."
        end
        add(r)
    end
    local ledger=d.services.ledger
    if ledger and ledger.state~="closed" then
        -- A stopped bookkeeper cannot answer an account query. Independent
        -- namespace and service descriptions should still be usable.
        local ok,payers=pcall(accounts,actor,d.caps.ledger)
        if not ok and #out==0 then error(payers,0) end
        for _,sponsor in ipairs(ok and payers or {}) do
            if name==sponsor then
                add({kind="account",ledger=ledger.ledger,rights=ledger.rights,unit="ns"})
            end
        end
    end
    if actor=="user" and #out==0 then
        for _,item in ipairs(commands) do
            if item[1]==name then
                add({kind="command",purpose=item[3],example="(cadet."..name..item[2]..")"})
                break
            end
        end
    end
    return #out>0 and out or nil
end

-- Old inspection commands must respect the same boundary. Keep internal
-- adapters private so a captured console function checks its actual caller.
-- Ordinary callbacks still share the trusted Lua VM. The two restricted
-- callback types retain their smaller, single-operation interfaces.
local scoped={}
function scoped.spaces() return names(directory(caller()).spaces) end
function scoped.bindings(actor)
    local result=api.capabilities(actor)
    for slot,cap in pairs(result) do
        if cap.target then result[slot]=cap.target end
    end
    return result
end
function scoped.resolve(actor,slot)
    subject(actor)
    return api.capabilities()[slot]
end
local function bound(name)
    assert(directory(caller()).spaces[name],"Space outside this namespace")
end
function scoped.bind(actor,slot,name)
    subject(actor)
    bound(name)
    return api.bind(actor,slot,name)
end
for _,key in ipairs({"show","get","put","remove","snapshot"}) do
    scoped[key]=function(name,...)
        bound(name)
        return api[key](name,...)
    end
end
for _,key in ipairs({"history","info"}) do
    scoped[key]=function(name,...)
        bound(name)
        assert(bridge.liveSpaces[name] or (key=="info" and name==bridge.ledgerMount),"collection owner only")
        return api[key](name,...)
    end
end
-- A console receipt can contain other actors' balances, guest pids and
-- host paths. Return only the fields of this operation to a worker.
local function receipt(r)
    local out={}
    for _,field in ipairs({"status","outcome","ledger","attempt","epoch","generation","ref","delivery","actor","sponsor",
                           "ms","count","unit","funded","available","held","spent","forfeited"}) do
        out[field]=r[field]
    end
    -- A successful handoff reports just the credit the holder supplied.
    if r.status=="funded" and r.actor and r.remaining_us and r.remaining_us[r.actor] then
        out.remaining_us={[r.actor]=r.remaining_us[r.actor]}
    end
    return out
end
for _,key in ipairs({"spend","give","surrender","deposit","receipt","balance","ack","unacked","track-deposit"}) do
    scoped[key]=function(...) return receipt(api[key](...)) end
end
function scoped.run(actor,slot,...)
    if slot=="ledger" then return receipt(api.run(actor,slot,...)) end
    return api.run(actor,slot,...)
end
for _,key in ipairs({"station","actors","services","accounts","capabilities","describe","namespace"}) do
    scoped[key]=api[key]
end
local function expose(method,worker)
    return function(...)
        if caller()=="user" then return method(...) end
        assert(worker,"collection owner only")
        return worker(...)
    end
end
local public={}
for key,value in pairs(api) do
    if type(value)=="table" then
        public[key]={}
        for name,method in pairs(value) do public[key][name]=expose(method) end
    else
        public[key]=expose(value,scoped[key])
    end
end
if bridge.available then
    for key in pairs(public) do
        if not bridge.available[key] then public[key]=nil end
    end
end
return public
