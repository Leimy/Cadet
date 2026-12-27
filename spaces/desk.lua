-- Trusted hosted session. Each namespace is a journaled Space. Only the
-- coroutine that executes hosted calls belongs to this particular session.
local R=dofile("spaces/records.lua")
local inputs=dofile("spaces/inputs.lua")
local root,attach,create,list=space_root,attach_log,create_log,list_spaces
attach_log,create_log,list_spaces,space_root=nil,nil,nil,nil
local collection
if os.getenv("CADET_LIVE") then
    collection=assert(loadfile("spaces/collection.lua"))(desktop_request,native_request_id)
    create,list=collection.create,collection.list
end
local spaces,workers={},{}
local shared,branchID=nil,native_request_id
local running={}
local principal="user"
local function tracking(name)
    local job=running[coroutine.running()]
    if job and job.name==name then return job.reads end
end
local api,formulas={}
local liveSpaces={}
local function label(s)
    assert(type(s)=="string" and #s<=40 and s:match("^[a-z][a-z0-9-]*$"),
           "use a lowercase name of up to 40 letters, digits and hyphens")
    return s
end
-- Ordinary labels never contained underscores. A namespace has a stable
-- name, even when an actor and its program have the same label.
function api.namespace(actor)
    return "ns_"..label(actor)
end
local function actorOf(name)
    return type(name)=="string" and name:match("^ns_(.*)$") or nil
end
local ledgerMount
local function spaceName(name)
    assert(not shared or name~=shared.mount,"fork the Station Space before editing")
    assert(name~=ledgerMount,"managed ledger Space. Use deposit, refuel or compact")
    assert(not liveSpaces[name],"read-only guest Space")
    label(actorOf(name) or name)
    return name
end
local function exists(name)
    if spaces[name] then return true end
    for _,saved in ipairs(list()) do if saved==name then return true end end
    return false
end
local function keyname(s)
    assert(type(s)=="string" and #s<=64 and s:match("^[%w-]+$"),"invalid record name")
    return s
end
local function value(r)
    if not r then return nil end
    if not r.value then return r.body end
    local number=tonumber(r.value)
    if math.type(number)=="integer" and tostring(number)==r.value then return number end
    return r.value
end
-- A limited binding is a single journal row. Its tag cannot be a Space
-- name. Ordinary data rows with similar text remain ordinary strings.
local books=dofile("spaces/ledgers.lua")
local function grant(row)
    if not row or not row.value then return end
    local worker,names=row.value:match("^route_([a-z0-9-]+)_(.+)$")
    if not worker then return books.decode(row.value) end
    local targets={}
    for name in names:gmatch("[^_]+") do targets[#targets+1]=name end
    return {worker=worker,slot="work",targets=targets}
end
local function binding(s,row)
    return (s.actor and grant(row)) or value(row)
end
local function origin(dir,lines)
    local f
    if collection then
        if not lines then return nil end
    else
        local err,code
        f,err,code=io.open(dir.."/origin","r")
        if not f then assert(code==2,err); return nil end
        lines=f:lines()
    end
    local parent=lines()
    local station,branch=parent:match("^station/(%x+)/(job%-%x+)$")
    if station then parent=shared.name else spaceName(parent) end
    local g,n,count=assert(lines()):match("^base (%d+) (%d+) (%d+)$")
    local base={parent=parent,station=station,branch=branch,g=tonumber(g)-1,n=tonumber(n),rows={}}
    for _=1,tonumber(count) do
        local r=assert(R.parse(lines()))
        assert(r.g<=base.g and r.n<=base.n and not base.rows[r.key])
        base.rows[r.key]=r
    end
    local line=lines()
    -- Negative input versions are part of a fork's initial snapshot.
    -- The merge base uses the cut cursor for all missing names.
    while line and line:match("^removed ") do line=lines() end
    assert(line=="seal "..n and not lines())
    if f then assert(f:close()) end
    return base
end
local function open(name)
    spaceName(name)
    if spaces[name] then return spaces[name] end
    local dir=root.."/"..name
    local hint=(name=="clerk" or name=="router") and
        (". Use (cadet."..name..") to install the native example") or ""
    assert(exists(name),"unknown Space: "..name..hint)
    local store={named=true}
    local send=assert(loadfile("spaces/space.lua"))(store)
    local lines
    if collection then lines=collection.attach(send,name,store)
    else attach(send,dir,store) end
    local s={name=name,actor=actorOf(name),send=send,state=store.inspect,base=origin(dir,lines)}
    spaces[name]=s
    return s
end
function api.new(name)
    create(root,spaceName(name))
    return api.info(name)
end
function inputs.external(name,key)
    local state=open(name).state()
    if formulas.managed(state,key) then return "mixed" end
    return inputs.version(state,key)
end
function api.spaces()
    local all=list()
    table.sort(all)
    return all
end
function api.info(name)
    local s=open(name)
    local state=s.state()
    return {name=name,actor=s.actor,generation=state.g,cursor=state.n,parent=s.base and s.base.parent,
            station=s.base and s.base.station,forkedAt=s.base and s.base.n,baseGeneration=s.base and s.base.g}
end
function api.where(name)
    if not name then return root end
    local s=open(name)
    if collection then
        return {source="guest",name=name,lifetime="persistent",volume="spaces.raw",
                directory="guest://spaces/"..name,origin=s.base and s.base.parent}
    end
    local dir=root.."/"..name
    return {directory=dir,journal=dir.."/space.log",origin=s.base and dir.."/origin"}
end
function api.reads(name,key)
    local state=open(name).state()
    local row=state.rows[keyname(key)]
    local reads=row and row.reads or state.removedReads[key]
    if not reads then return nil end
    local out={}
    for k,v in pairs(reads) do out[k]=v end
    return out
end
api.inputs=api.reads
function api.history(name,key)
    local s=open(name)
    local state=s.state()
    keyname(key)
    local entries={}
    local function record(row,kind)
        if row.key==key then
            entries[#entries+1]={version=row.version,action=kind or row.kind,
                value=row.kind~="Delete" and binding(s,row) or nil}
        end
    end
    for _,row in ipairs(state.frozen) do record(row,"snapshot") end
    for _,row in ipairs(state.events) do record(row) end
    return {cut=state.cut,entries=entries}
end
function api.fork(parent,name)
    spaceName(name)
    local remote=shared and parent==shared.mount
    local source=remote and {state=shared.load} or open(parent)
    assert((source.actor~=nil)==(actorOf(name)~=nil),
           "fork a namespace with (cadet.fork-actor :worker :other), data with cadet.fork")
    local state=source.state()
    -- Grants belong to an actor. A fork needs its own.
    local rows={}
    for _,r in ipairs(R.freeze(state.rows)) do
        if not source.actor or not grant(r) then rows[#rows+1]=r end
    end
    -- Child cursors continue above inherited versions, in a fresh generation.
    local seed={("base %d %d %d"):format(state.g+1,state.n,#rows)}
    for _,r in ipairs(rows) do seed[#seed+1]=R.encode(r) end
    for key,n in pairs(state.removed) do
        seed[#seed+1]=("removed %s %d"):format(key,n)..inputs.encode(state.removedReads[key])
    end
    seed[#seed+1]="seal "..state.n
    create(root,name,remote and shared.origin(state) or parent,seed)
    return api.info(name)
end
function api.boot(name)
    assert(collection and principal=="user","boot requires the live desktop owner")
    if name and name~="desktop-boot" then
        local base=open(label(name)).base
        assert(base and base.parent=="desktop-boot","select a direct fork of :desktop-boot")
    end
    return collection.boot(name)
end
api["fork-actor"]=function(parent,child)
    return api.fork(api.namespace(parent),api.namespace(child))
end
function api.show(name)
    local s=open(name)
    local out,state,reads={},s.state(),tracking(name)
    if reads then reads["*"]="0-0" end
    for k,r in pairs(state.rows) do
        if reads then inputs.observe(reads,state,k) end
        if k:sub(1,1)~="_" and formulas.current(state,k) then out[k]=binding(s,r) end
    end
    return out
end
function api.get(name,key)
    local s=open(name)
    local state,reads=s.state(),tracking(name)
    keyname(key)
    assert(formulas.current(state,key),"pending formula. Inspect (cadet.formula :"..name.." :"..key..")")
    if reads then inputs.observe(reads,state,key) end
    return binding(s,state.rows[key])
end
function api.compact(name)
    local s=open(name)
    local state=s.state()
    local g=state.g
    if not state.copying then
        if s.send("compact "..g.." begin")=="busy" then return api.info(name) end
        g=g+1
    end
    while s.state().copying do s.send("compact "..g.." step") end
    formulas.refresh(s)
    return api.info(name)
end

local fixed={["boot-display"]=true,["boot-nic"]=true,["boot-ipv4"]=true,
             ["boot-udp"]=true,["boot-application"]=true}
local function write(s,key,v,expected,id,reads,delegating)
    if collection then
        assert(not fixed[s.name],"installed system program. Fork it before editing")
        if s.name=="desktop-boot" then
            assert(principal=="user","only the owner may select startup clients")
            assert(key=="extra" or ((key=="clock" or key=="simulation") and (v==nil or v==key)),
                   "system roles are fixed. Use :extra for another drawing actor")
            if v then label(v) end
        end
    end
    -- Enforce the binding shape on every path, including put and merge.
    if s.actor then
        label(key)
        if v~=nil and not delegating then
            assert(key~="ledger","use cadet.bind-ledger or cadet.grant-ledger")
            if not liveSpaces[v] then open(v) end
        end
    end
    local state=s.state()
    local body
    if v==nil then
        assert(expected,"cannot remove a missing record")
        body="Delete "..key.." "..expected.version
    else
        assert(math.type(v)=="integer" or type(v)=="string","expected integer or token")
        local text=tostring(v)
        assert(#text<=240 and text:match("^[%w_-]+$"),"expected one token of up to 240 characters")
        body=expected and ("Change "..key.." "..expected.version.." "..text)
                      or ("Create "..key.." "..state.g.." "..text)
    end
    id=id or ("local-"..state.g.."-"..(state.n+1))
    local record="v2 "..id.." "..body..inputs.encode(reads or tracking(s.name) or {})
    assert(#record<=448,"record and read set exceed 448 bytes")
    local result=s.send(("publish %d %s"):format(state.g,record))
    if result=="full" then error("Space full. Use (cadet.compact :"..s.name..")") end
    assert(result:match("^stored ") or result:match("^seen "),result)
    return result
end
local function dataSpace(name)
    assert(not actorOf(name),"choose a data or program Space for this operation")
    return open(name)
end
formulas=assert(loadfile("spaces/formulas.lua"))(api,dataSpace,write,value,keyname,label,inputs)
local function slotVersion(actor,slot)
    return inputs.version(open(api.namespace(actor)).state(),slot)
end
local withdraw,accountPath,bridge=assert(loadfile("spaces/guest.lua"))(api,dataSpace,write,value,keyname,label,inputs,formulas,slotVersion,collection)
api.disk,api.sql,bridge.book,bridge.grants,bridge.diskProfile=assert(loadfile("disk/api.lua"))(api,label,bridge.id)
-- Install the bundled example once per collection. An existing executable
-- may be a user's custom build, so never replace it during setup.
local function sample(name)
    if exists(name) then
        local state=open(name).state()
        if state.rows["elf-aarch64"] then return api.show(name) end
        assert(not state.rows.arch or value(state.rows.arch)=="aarch64",
               name.." already selects another architecture")
    end
    local path="build/native/"..name..".elf"
    local file=assert(io.open(path,"rb"),"missing "..path..". Run ./native/build.sh from Keel first")
    file:close()
    if not exists(name) then
        api.new(name)
        api.put(name,"arch","aarch64")
    end
    api.executable(name,"aarch64",path)
    return api.show(name)
end
function api.clerk() return sample("clerk") end
function api.router() return sample("router") end
local function editable(s,key)
    assert(not formulas.managed(s.state(),keyname(key)) and not formulas.manual(s.state(),key),"remove the formula with cadet.undefine first")
end
function api.put(name,key,v)
    assert(v~=nil,"use cadet.remove to delete a record")
    local s=open(name)
    editable(s,key)
    write(s,key,v,s.state().rows[key])
    formulas.refresh(s)
    -- Returning a write's value must not invent a read of that output.
    return value(s.state().rows[key])
end
function api.remove(name,key)
    local s=open(name)
    editable(s,key)
    local result=write(s,key,nil,s.state().rows[key])
    formulas.refresh(s)
    return result
end

-- Resolve from the current journal on each dispatch, including after a
-- merge. A previously issued view keeps its original target.
function api.bind(actor,slot,name)
    local ns=api.namespace(actor)
    label(slot)
    if not liveSpaces[name] then open(name) end
    if not exists(ns) then api.new(ns) end
    local state=open(ns).state()
    if value(state.rows[slot])==name then return name end
    if state.room==0 then api.compact(ns) end
    return api.put(ns,slot,name)
end
local function namespaceOf(actor)
    local ns=api.namespace(actor)
    assert(exists(ns),"unknown actor: "..actor..". Create it with cadet.bind or cadet.fork-actor")
    return ns
end
function api.bindings(actor)
    return api.show(namespaceOf(actor))
end
local supervise,limited=assert(loadfile("spaces/supervision.lua"))(api,open,write,label,exists,namespaceOf,grant,withdraw)
-- A nested coroutine created by a hosted callback inherits its caller
-- for the duration of this synchronous dispatch.
local function caller() return principal end
local request=books.install(api,open,write,label,exists,namespaceOf,limited,accountPath,caller,bridge)
local function loop(...)
    local args=table.pack(...)
    while true do
        args=table.pack(coroutine.yield(pcall(table.unpack(args,1,args.n))))
    end
end
function api.run(actor,slot,job,...)
    assert(caller()=="user" or caller()==actor,"only the owner can dispatch another actor")
    local name=assert(api.get(namespaceOf(actor),label(slot)),"unbound slot: "..slot)
    assert(not running[workers[actor]],"actor already running")
    if slot=="ledger" then return request(actor,job,...) end
    if type(name)=="table" then return supervise(name,job,...) end
    if not liveSpaces[name] then open(name) end
    local view={name=name,get=function(k) return api.get(name,k) end,
                put=function(k,v) return api.put(name,k,v) end,
                remove=function(k) return api.remove(name,k) end,
                show=function() return api.show(name) end,
                snapshot=function() return api.snapshot(name) end}
    if liveSpaces[name] then
        view.history=function(k) return api.history(name,k) end
        view.info=function() return api.info(name) end
    end
    local worker=workers[actor] or coroutine.create(loop)
    workers[actor]=worker
    running[worker]={actor=actor,name=name,reads={}}
    local previous=principal
    principal=actor
    local r=table.pack(coroutine.resume(worker,job,view,...))
    principal=previous
    running[worker]=nil
    assert(r[1],r[2])
    assert(r[2],r[3])
    return table.unpack(r,3,r.n)
end

-- Compare the exact inherited row, fork tip and current parent. The common
-- ancestor is independent of both live journals, including after compaction.
local function plan(name)
    local s=open(name)
    local base=assert(s.base,"main has no parent")
    local parent=base.station and {state=function() return shared.load(base.station) end} or open(base.parent)
    local p,f=parent.state(),s.state()
    local keys,changes={},{}
    for key in pairs(base.rows) do keys[key]=true end
    for key in pairs(f.rows) do keys[key]=true end
    for key in pairs(keys) do
        local was,now,want=base.rows[key],p.rows[key],f.rows[key]
        if (not was or not want or was.version~=want.version) and not key:match("^[@_]") then
            local op=inputs.operation(base.branch or name,want,f.removed[key])
            local reads=want and want.reads or f.removedReads[key]
            local status,stale,translated
            if s.actor and (grant(want) or grant(now)) then status="managed"
            elseif formulas.managed(p,key) or formulas.managed(f,key) then status="managed"
            elseif (formulas.manual(p,key) or formulas.manual(f,key)) and
                   (not want or not reads or not reads["_calc-"..key]) then status="managed"
            elseif now and want and now.id==op and now.value==want.value then status="already"
            elseif was and not now then status=want and "deleted" or "already"
            elseif was and now.version~=was.version then status="changed"
            elseif not was and now then status="occupied"
            elseif not was and (p.removed[key] or 0)>base.n then status="deleted"
            elseif not reads and p.n~=base.n then status="untracked"
            else
                stale,translated=inputs.validate(base.branch or name,key,reads or {},base,f,p)
                status=stale and "stale" or "ready"
                if not stale and formulas.manual(f,key) and not inputs.published(name,reads,f,p) then
                    status="inputs"
                end
            end
            changes[key]={status=status,base=binding(s,was),parent=binding(s,now),fork=binding(s,want),
                          action=not want and "delete" or was and "change" or "create",
                          stale=stale,id=op,expected=now,translated=translated}
        end
    end
    return parent,changes,p,s.base
end
function api.diff(name)
    local _,changes=plan(name)
    for _,r in pairs(changes) do r.id,r.expected,r.translated=nil,nil,nil end
    return changes
end
function api.merge(name,keys)
    assert(type(keys)=="table" and #keys>0,"select a vector of record names")
    local parent,changes,p,base=plan(name)
    local results={}
    local needed=0
    for _,key in ipairs(keys) do
        keyname(key)
        assert(not results[key],"duplicate selection")
        results[key]="unchanged"
        if changes[key] and changes[key].status=="ready" then needed=needed+1 end
    end
    if base.station then
        -- Re-evaluate target and read set on any intervening commit.
        for _,key in ipairs(keys) do
            for attempt=1,4 do
                local r=changes[key]
                results[key]=not r and "unchanged" or r.status~="ready" and r.status
                             or shared.commit(p,base,key,r)
                if results[key]~="retry" then break end
                parent,changes,p=plan(name)
            end
        end
        return results
    end
    local state=parent.state()
    assert(needed<=state.room,"compact the parent or select fewer keys before merging")
    for _,key in ipairs(keys) do
        local r=changes[key]
        if r then
            results[key]=r.status=="ready" and write(parent,key,r.fork,r.expected,r.id,r.translated) or r.status
        end
    end
    if needed>0 then formulas.refresh(parent) end
    return results
end
function api.surface(name)
    label(name)
    if not exists(name) then
        api.new(name)
        api.put(name,"kind","draw-v1")
    end
    assert(api.get(name,"kind")=="draw-v1","already a different kind of Space")
    return name
end
function api.painter()
    if not exists("painter") then api.new("painter") end
    if not api.get("painter","elf-aarch64") then
        api.executable("painter","aarch64","build/display/scene.elf")
    end
    return "painter"
end
local commands={
    {"station","","Show your environment. On the live desktop (c.show :station) lists published services and (c.show :outputs) reads results."},
    {"actors","","List visible actor names. Saved namespaces can outlive executions. The owner may append an actor to preview its view."},
    {"services","","List visible services. On the live desktop, pass a drawing actor's name to ask that guest actor."},
    {"ask"," :simulation :gravity","Read a guest input. Pass a saved Station row alone to read that execution’s latest output."},
    {"accounts","","List funded sponsor names on the selected ledger. A delegate sees only its own grant's payer, even before a deposit."},
    {"capabilities"," :user","Inspect the named actor's namespace rights. Omit the actor for your own. Results cannot be spent."},
    {"describe"," :driver","Describe a visible name or command. In the live desktop try (c.describe :seconds :clock)."},
    {"sql.open"," :hvf [cpus]","Boot SQLite with its own block device. Call (cadet.sql.fund :first) once. See sql/README.md."},
    {"sql.deposit"," :compute 50 :first","Owner shortcut to the guest ledger. For ordinary deposits select it with (cadet.bind-ledger :user :sql)."},
    {"sql.balance"," :compute","Read the guest account in ns. (cadet.sql.status) shows separate application and machine CPU time."},
    {"sql.exec",' "SELECT sqlite_version()"',"Run SQL inside the guest. Results are in :text. Use (cadet.sql.collect) for a pending reply."},
    {"disk.open"," :hvf [cpus]","Boot the program disk. Use (cadet.disk.fund :first) for a demo grant. See disk/README.md."},
    {"disk.edit"," :editor :draft 3 9 1 \"*\"","Replace bytes at a zero-based offset on revision 3 of a granted fork."},
    {"display"," :clock","Inspect a live desktop actor, or omit the name for all current actors. A paused client has credit but needs :display to draw. Click Funding in Drawterm or check (c.balance :desktop) before (c.refuel :display :desktop 250)."},
    {"present"," :clock","Move or resume the running actor on its current :surface binding. Its program, inputs and grant stay the same. Only one writer per surface."},
    {"build",' :zulu "display/utc.adb"',"In --live, first (c.fork :timepiece :zulu). Import the Ada body and optionally a matching .ads path. The Mac builds an ELF. Use (c.build :zulu) to rebuild saved text, or (c.text :gnat :diagnostics) for messages."},
    {"text"," :timepiece :source","Read the text behind a record. To replace it in your fork, use (c.text :zulu :source edited). An optional Ada specification goes under :interface. The --live desktop saves edits across launches."},
    {"boot"," :quiet","Try a direct fork of :desktop-boot once on the next boot. (c.boot) shows status. (c.boot :desktop-boot) cancels."},
    {"start"," :utc","Start from the saved bindings, then (c.refuel :utc :time 50). For automatic startup with up to 50 ms from :time use (c.put :desktop-boot :extra :utc). Undo with (c.remove :desktop-boot :extra)."},
    {"restart"," :simulation","Replay a retired actor's last accepted ELF and input from this boot. Use start after rebooting or rebuilding. Both need fresh CPU credit."},
    {"kill"," :simulation","Retire a drawing actor or the :sqlite query actor. Keep the namespace. A saved display record targets one execution."},
    {"hide"," :simulation","Withdraw the current display route. The actor keeps its state and grant."},
    {"surface"," :sky","Create a destination. Bind it with (c.bind :utc :surface :sky). Use start for a new actor or present for a running one."},
    {"painter","","Install the SPARK painter in a program Space. Run ./display/build.sh first."},
    {"draw"," :artist :dusk","Boot the bound painter on Keel and send :dawn, :dusk or :night to its surface over vsock."},
    {"new"," :clerk","Create an empty Space with no parent."},
    {"spaces","","List saved Spaces."},
    {"where"," :main","Show the journal path or a guest Space's location and lifetime. Omit the name for the collection directory."},
    {"info"," :main","Show generation, cursor and fork ancestry."},
    {"show"," :main","Read the current records."},
    {"get"," :main :rate","Read one value. A missing name returns nil."},
    {"put"," :main :rate 6","Create or replace a value immediately."},
    {"remove"," :trial :rate","Delete a record from this Space."},
    {"fork"," :main :trial","Create a local fork. With --station HOST, fund :nic, :ipv4, :udp and :application. Then (c.fork :shared :draft) saves an offline draft over UDP. Inspect (c.diff :draft) before (c.merge :draft [:rate])."},
    {"namespace"," :worker","Return the name of the actor's Space, ns_worker. The first bind creates it."},
    {"bind"," :worker :work :trial","Save work -> trial in the worker's namespace for future calls."},
    {"bindings"," :worker","Show the actor's saved bindings and grants."},
    {"resolve"," :worker :work","Inspect the collection, namespace, binding version and actual target. Use :ledger to inspect the payer and rights."},
    {"bind-ledger"," :user :sql","Select the prompt's ledger. Use :desktop in Drawterm, :host in hosted sessions or :sql for the private SQL guest ledger. Selection survives restart."},
    {"grant-ledger"," :worker :billing [:spend] 20","Grant rights on one account in the selected ledger. Choose :balance, :deposit and/or :spend. The per-grant limit is in ms. For SQL spending append :sqlite or :driver. In Drawterm use reserve and give for spending."},
    {"spend"," :worker 20 :invoice","Use the worker's ledger grant. On :host launch its own native program. On :sql fund its approved recipient. For a remote grant use its exact amount and reference, then collect by ticket."},
    {"endpoint"," :worker","Receiver owner obtains the worker address for this native ledger. Use a trusted channel to send it home."},
    {"lend"," :compute 20 :invoice peer :worker","Home SQL owner reserves 20 ms for one job at the receiving endpoint. A retry returns the same ticket."},
    {"loan"," :compute :invoice","Inspect the home reservation or settled receipt, including its original ticket."},
    {"accept"," grant","Receiving owner installs a trusted home grant as a spend-only ledger binding. See net/lend.fnl for the SSH handoff."},
    {"settle"," receipt","Home SQL owner submits a trusted receipt. Replaying it cannot charge twice."},
    {"delegate"," :supervisor :desk :worker [:quote :estimate]","Allow only worker/work redirects. Try (cadet.run :supervisor :desk (fn [n] (n.put :work :estimate)))"},
    {"router","","Install the sample supervisor ELF in the router program Space."},
    {"supervise"," :supervisor :desk :estimate :ops 250","Run the bound supervisor on ops credit. Revoke during execution or collect the decision."},
    {"revoke"," :supervisor :desk","Remove a routing grant or use (cadet.revoke :worker :ledger) to prevent new spending."},
    {"fork-actor"," :worker :other","Copy ordinary bindings into ns_other. Ledger and supervisor grants stay with their owner."},
    {"run"," :worker :work (fn [s k] (s.get k)) :rate","Resolve work for worker. Call the function with that Space view, then any extra arguments."},
    {"reads"," :trial :total","Which inputs produced total? Returns saved versions, {} for no inputs or nil for unknown."},
    {"inputs"," :trial :total","Alias of reads. Show the inputs to one saved output."},
    {"snapshot"," :main","Read rows with their cursor. Use (c.snapshot :ledger :time) for one account and its generation."},
    {"history"," :trial :rate","Show the retained snapshot and subsequent changes to this name."},
    {"cpus","","Return the native launch default (CADET_CPUS or 4). An explicit count overrides it."},
    {"connect"," :hvf :network 10","The live desktop is already connected. From a standalone REPL, build ./net/initial/build.sh for UDP on the SPARK kernel. Choose :native for clerks with UDP or omit the profile for the four-CPU Lua guest. Use :tcg for emulation. Both network profiles accept an optional ledger path before the CPU count (4 to 36, default from cadet.cpus)."},
    {"clerk","","Install the sample native program in the clerk Space. Run ./native/build.sh first."},
    {"executable",' :clerk :aarch64 "build/native/clerk.elf"',"Copy an ELF into the collection and publish its name in the program Space."},
    {"spawn"," :worker :billing 50 :invoice","Reserve 50 ms and run the bound native program. Omit the final ID to generate a ticket."},
    {"spawn-all"," [[:worker :billing 250 :invoice] [:other :sales 200 :estimate]]","Release up to eight funded clerks together. Optional {:steal-ms 3 :recovery-grace-ms 12} lets idle CPUs take queued turns after 3 ms and recover running turns 12 ms past their timer limit. Either option works alone. Collect by ID."},
    {"scheduler-on"," 2 :forward :ops2 100 3","Run a private scheduler for CPU 2. Reserve 100 ms from ops2 and allow 3 ms per decision. Supply only the CPU to retire its local pair."},
    {"backup-on"," 2 :reverse :reserve2 100 5","Arm a standby for CPU 2 only. Supply just the CPU to disarm the standby."},
    {"scheduler"," :forward :ops 100 3","Install one shared policy for CPUs without a local override. Reserve 100 ms from ops. Omit arguments to retire the shared pair."},
    {"backup"," :reverse :reserve 100 5","Preload a separately funded standby for the shared policy. Omit arguments to disarm it."},
    {"schedulers","","List scheduler grants and bills. Each clerk slice names the issuing epoch in policy. Zero means resident scheduling."},
    {"jobs","","List native requests for this collection. Optionally supply the SQLite ledger path."},
    {"stage",' :worker :billing 50 :first "build/storage/orders.sqlite"',"Save the bound native job for a storage guest. Reuse the request ID only for an identical submission."},
    {"recover",' :quote :first "build/storage/orders.sqlite"',"Check a published native receipt and import total into the original fork once."},
    {"install",' :shop :billing 50 "build/storage/shop.sqlite"',"Install the saved total formula, units and rate as a SQLite Space revision."},
    {"deposit"," :billing 100 :initial","Credit 100 CPU ms once. Optional fourth argument is the generation (defaults to 1). Retry with the original generation. Check a lost reply with (c.receipt :billing 100 :initial 1)."},
    {"receipt"," :billing 100 :initial 1","Check an exact deposit without adding credit. Read :outcome, even after compaction. Only not-committed confirms a closed generation had no such name. Requires deposit rights."},
    {"unacked"," :billing","Count your pending deposit receipts and show the first request to check with c.receipt."},
    {"ack"," reply","After recording the final outcome, release your claim. The last acknowledgement of a closed generation reclaims it."},
    {"receipt-status"," :billing 1","Owner only. Count pending requests and distinct depositors for this generation. Legacy evidence needs manual review."},
    {"track-deposit"," :billing 100 :initial 1","Register before sending if the message may never arrive. Adds no credit. Ordinary deposits register automatically."},
    {"forget-receipts"," :billing 1","Owner only. Retire legacy evidence after reconciliation. Returns busy for a pending acknowledgement or open generation."},
    {"bookkeeper","","Inspect the live desktop bookkeeper's remaining ticks and recovery grants without running it."},
    {"balance"," :billing","Read user/ledger in nanoseconds. An explicit path selects a hosted database."},
    {"submit",' :trial :total :billing 50 "(fn [s] (* (s.get :units) (s.get :rate)))"',"Send fork inputs and a millisecond grant. Omit source for a saved formula."},
    {"collect"," :invoice","Collect a native ticket, optionally with its ledger path. With no arguments, wait for this session's outstanding reply."},
    {"network","","Read boot, packets, IRQs and grants. (. (c.network) :peer) identifies the desktop test peer or LAN Station. The desktop and :network report scheduler turns and serial cutoffs. :native reports IPIs and the last all-CPU idle interval."},
    {"system-budget","","Only on :native. Read dispatch and recovery credit. Configure once per boot with {:period-ms 2000 :service-us 50000 :reserve-us 5000 :initial-ticks 1}."},
    {"refuel-system"," (cadet.system-budget)","Only on :native. Restore exhausted dispatch credit once this period. The recovery reserve pays for this operation. Use (cadet.udp) to collect a waiting reply."},
    {"refuel"," :simulation :physics 1 :second","Grant :simulation 1 ms of guest CPU from :physics. Use 1..250 ms and a fresh reference per grant. Live display actors generate a new :ref if omitted. For a retry reuse the reference and, on SQL or the live desktop, append the original epoch."},
    {"reserve"," :physics 1 :second","Hold 1..250 ms for :sqlite or :driver on :sql, or a live display actor on :host. Save the grant. Optional reference and epoch."},
    {"give"," :simulation grant","Transfer once. An active actor leaves a new reservation usable. For a prepared guest grant retry the same recipient."},
    {"surrender"," grant","Return a reserved grant to the payer before transfer."},
    {"ledger-epoch"," :physics","Get this sponsor's deposit and local grant generation on the selected ledger."},
    {"compact-ledger"," :physics","Fold deposit and closed local grant receipts and advance the sponsor's epoch. Append the old epoch for a retry. Open local grants return busy."},
    {"udp",' 7001 "Hello, Keel!"',"Send up to 1472 bytes. Attach with --station HOST. Use --peer HOST --portable for a temporary guest. Omit both for the Mac test peer. Port 7000 echoes and 7001 uppercases ASCII. Space commands use 7002 internally. If a local actor is exhausted, refuel it. Call (cadet.udp) to collect a pending reply without resending."},
    {"disconnect","","Leave admitted native work running through settlement. Direct Fennel submissions lose their uncollected reply."},
    {"define",' :main :total "(fn [s] (* (s.get :units) (s.get :rate)))"',"Save Fennel source, initially unfunded. Append :manual for explicit Recompute and selective publication."},
    {"fund"," :main :total :billing 5000","Grant hosted Lua instructions in this session. Automatic formulas run now. Manual ones wait for recompute."},
    {"recompute"," :trial :total","Run a funded manual formula once. Inspect charged and left in hosted Lua instructions."},
    {"formula"," :main :total","Inspect source, last result, status and grant. Omit the key to list formulas."},
    {"undefine"," :main :total","Remove the formula, its cached result and its grant."},
    {"diff"," :trial","Preview changes and stale inputs relative to the parent."},
    {"merge"," :trial [:total]","Publish selected records if their inputs and targets still match."},
    {"compact"," :main","Save current state and reclaim log space. For a sponsor use (c.compact :ledger :physics 1) with the generation read from its row."},
}
function api.help(topic)
    if topic=="help" then topic=nil end
    for _,item in ipairs(commands) do
        if not topic or item[1]==topic then
            print(("(cadet.%s%s)\n    %s"):format(item[1],item[2],item[3]))
            if topic then return end
        end
    end
    assert(not topic,"unknown command. Use (cadet.help) to list commands")
    print("Examples only. (cadet.help :run) for one command. ,help for Fennel. Ctrl-D to exit.")
end
if not exists("main") then create(root,"main") end
if not exists(api.namespace("user")) then api.bind("user","work","main") end
-- Upgrade a pre-ledger collection once. A tombstone is a revocation.
local user=open(api.namespace("user")).state()
if not os.getenv("CADET_STUDIO") and not user.rows.ledger and not user.removed.ledger then api["bind-ledger"]("user","host") end
liveSpaces=assert(loadfile("spaces/live_spaces.lua"))(api,bridge.desktop)
bridge.liveSpaces=liveSpaces
shared=assert(loadfile("spaces/shared.lua"))(api,bridge.spaceUDP,R,value,exists,branchID,caller)
-- Never obscure a user's pre-existing journal with a service mount.
ledgerMount="ledger"
local suffix=0
while exists(ledgerMount) do
    suffix=suffix+1
    ledgerMount="cpu-ledger-"..suffix
end
bridge.ledgerMount=ledgerMount
assert(loadfile("spaces/ledger_space.lua"))(api,caller,ledgerMount,bridge.hostExists)
if os.getenv("CADET_STUDIO") or (os.getenv("CADET_LIVE") and os.getenv("CADET_IMAGES")) then
    -- Apply defaults only to names that have never been set. A missing
    -- binding with a deletion record is an intentional revocation.
    local function seed(name,fields)
        if not exists(name) then api.new(name) end
        local s=open(name)
        for key,v in pairs(fields) do
            local state=s.state()
            if not state.rows[key] and not state.removed[key] then
                if s.actor then api.bind(s.actor,key,v)
                else api.put(name,key,v) end
            end
        end
    end
    if os.getenv("CADET_STUDIO") then
        assert(loadfile("mac/studio.lua"))(api,bridge,seed,exists,commands)
    else
        local boot=api.boot()
        if boot.rejected then print("Rejected :"..boot.rejected.." ("..(boot.detail or "invalid plan").."). Using :desktop-boot.")
        elseif boot.active~="desktop-boot" then print("Trying :"..boot.active.." for this boot only.") end
        bridge.mountPrograms(os.getenv("CADET_IMAGES"),seed,tonumber(os.getenv("CADET_DESKTOP_PHYSICS_MS")))
    end
end
if os.getenv("CADET_VZ") then
    assert(loadfile("mac/profile.lua"))(commands,bridge,api)
    assert(loadfile("mac/documents.lua"))(api,bridge,open,value,inputs,formulas,fixed,exists,label)
end
cadet=assert(loadfile("spaces/discovery.lua"))(api,caller,bridge,actorOf,exists,commands)
if arg[#arg]=="--repl" then
    c=cadet  -- interactive shorthand with exactly the same caller checks
    if os.getenv("CADET_LIVE") and os.getenv("CADET_DESKTOP_PHYSICS_MS") then
        assert(loadfile("display/funding.lua"))(cadet,bridge,caller)
    end
    local work=api.bindings("user").work or "(unbound)"
    if type(work)=="table" then work="(delegated)" end
    local location=os.getenv("CADET_STUDIO") and "Studio" or root
    print("Cadet  |  "..location.."  |  user/work -> "..work.."  |  c = cadet  |  (c.station)  (c.help)")
end
