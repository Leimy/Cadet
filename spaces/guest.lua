-- Each native request pins its own immutable set of version observations.
-- Only the hosted writer can publish a reply, after rechecking the fork.
local api,open,write,value,keyname,label,inputs,formulas,slotVersion,collection=...
local boot,send,receive,stop=connect_guest,send_job,collect_guest,disconnect_guest
local network,udp=network_guest,udp_guest
local system=system_guest
system_guest=nil
network_guest,udp_guest=nil,nil
local route,policyControl=route_guest,policy_guest
route_guest,policy_guest=nil,nil
connect_guest,send_job,collect_guest,disconnect_guest=nil,nil,nil,nil
local save=collection and collection.save or save_image
save_image=nil
local new_id=native_request_id
native_request_id=nil
local hz,job,arch,ledger,cpus,network_only
local clerks={}
local function account_path(path)
    path=path or ledger or (api.where().."/sponsors.sqlite")
    assert(type(path)=="string" and #path>0 and not path:find("%z"),"expected ledger path")
    return path
end
-- One default across native profiles. Explicit per-guest counts win.
function api.cpus(count)
    if count==nil then
        local raw=os.getenv("CADET_CPUS") or "4"
        count=raw:match("^%d+$") and tonumber(raw)
    end
    assert(math.type(count)=="integer" and count>=4 and count<=36,"choose 4..36 CPUs")
    return count
end
local sequence=0
function api.connect(mode,kind,path,count)
    assert(not os.getenv("CADET_LIVE"),"the desktop already has a guest. Use (c.network) or (c.udp 7001 \"hello\") here")
    assert(not hz,"already connected")
    mode=mode or "hvf"
    assert(kind==nil or kind=="native" or kind=="network","omit guest type for Lua or choose :network or :native")
    if type(path)=="number" and count==nil then count,path=path,nil end
    assert((not path and count==nil) or kind~=nil,"choose :network or :native for a ledger or CPU count")
    if count~=nil then assert(math.type(count)=="integer","expected an integer CPU count") end
    local db=kind and account_path(path) or nil
    if kind=="network" and os.getenv("CADET_RESIDENT") then db="guest:station" end
    local frequency,pid,machine,online=boot(mode,kind~=nil,db,db and api.cpus(count) or 4,kind=="network")
    network_only=kind=="network"
    if db then ledger=db end
    hz=frequency
    arch=machine
    cpus=online
    return {mode=mode,pid=pid,frequency=hz,cpus=cpus,arch=arch,ledger=db,
            kernel=network_only and "initial" or nil}
end
function api.disconnect()
    hz,job,arch,cpus,network_only=nil,nil,nil,nil,nil
    clerks={}
    stop()
end
local function exchange(operation,...)
    local r=table.pack(pcall(operation,...))
    if not r[1] then api.disconnect(); error(r[2]) end
    return table.unpack(r,2,r.n)
end
local displayRequest=desktop_request
desktop_request=nil
local live=os.getenv("CADET_LIVE")
local netActors={nic=true,ipv4=true,udp=true,application=true}
local function liveNetwork()
    local lines=displayRequest("network\n"):gmatch("[^\n]+")
    local boot,pid,count,frequency,pending,frames,received,irqs,sent,cutoffs,resumes=
        lines():match("^(b%x+) (%d+) (%d+) (%d+) (%d) (%d+) (%d+) (%d+) (%d+) (%d+) (%d+)$")
    assert(boot,"invalid desktop network report")
    local r={kernel="initial",boot=boot,pid=tonumber(pid),cpus=tonumber(count),frequency=tonumber(frequency),
             pending=pending=="1",frames=tonumber(frames),received=tonumber(received),
             nic_irqs=tonumber(irqs),sent=tonumber(sent),serial_cutoffs=tonumber(cutoffs),
             serial_resumes=tonumber(resumes),actors={},remaining_ticks={},worker_turns={}}
    for turns in lines():gmatch("%d+") do table.insert(r.worker_turns,tonumber(turns)) end
    assert(#r.worker_turns==r.cpus)
    r.serial_turns,r.worker_turns[1]=r.worker_turns[1],0
    r.peer={transport="test"}
    for line in lines do
        if line:match("^peer ") then
            local host,id,n,failed,resident=line:match("^peer (%S+) (b%x+) (%d+) ([01]) ([01])$")
            assert(host and id~=boot,"invalid peer report")
            r.peer={transport="udp",host=host,boot=id,cpus=tonumber(n),failed=failed=="1",resident=resident=="1"}
            break
        end
        local name,status,payer,attempt,grant,left=line:match("^(%w+) (%a+) (%S+) (%d+) (%d+) (%d+)$")
        assert(netActors[name] and not r.actors[name])
        left=tonumber(left)
        local a={actor=name,status=status,remaining_ticks=left,boot=boot,generation=1}
        if payer~="-" then
            a.attempt,a.sponsor,a.granted_ticks=tonumber(attempt),payer,tonumber(grant)
            a.spent_ticks=a.granted_ticks-left
        end
        r.actors[name],r.remaining_ticks[name]=a,left
    end
    return r
end
local function liveUDP(port,text)
    local answer
    if port then
        answer=displayRequest(("udp %d %d\n"):format(port,#text),text)
        -- Only a *new* submission may try to collect here. A second
        -- send must never pick up the previous caller's late reply.
        if answer=="submitted\n" then
            for _=1,2 do
                answer=displayRequest("collect-udp\n")
                if answer~="blocked 1 pending - 0\n" then break end
            end
        end
    else
        answer=displayRequest("collect-udp\n")
    end
    if answer=="none\n" then return nil end
    local data=answer:match("^data (%x*)\n$")
    if data then return (data:gsub("%x%x",function(hex) return string.char(tonumber(hex,16)) end)) end
    local pending,status,actor,id=answer:match("^blocked (%d) (%a+) (%S+) (%d+)\n$")
    assert(status,"invalid desktop UDP response")
    return {pending=pending=="1",status=status,actor=actor~="-" and actor or nil,
            attempt=id~="0" and tonumber(id) or nil}
end
function api.network()
    if live then return liveNetwork() end
    assert(arch and not job,"connect a native guest and finish any supervisor first")
    return exchange(network)
end
-- A boot-local machine allowance, independent of persistent actor grants.
local function systemReport(...)
    assert(not network_only,"shared dispatch budgets require :native. :network uses periodic scheduler grants")
    local r=exchange(system,...)
    r.frequency=hz
    if r.quiet_ticks then
        r.quiet_us=math.floor(r.quiet_ticks*(1000000/hz))
        r.exhausted=r.remaining_ticks==0
    end
    return r
end
api["system-budget"]=function(options)
    assert(arch and not job,"connect a native guest and finish any supervisor first")
    if options==nil then return systemReport() end
    assert(type(options)=="table","expected system budget options")
    for k in pairs(options) do
        assert(k=="period-ms" or k=="service-us" or k=="reserve-us" or k=="initial-ticks",
               "unknown system budget option")
    end
    local ms,us,res=options["period-ms"],options["service-us"],options["reserve-us"]
    assert(math.type(ms)=="integer" and ms>=10 and ms<=2000 and hz*ms//1000<=0x7fffffff,
           "period-ms must be 10..2000 within the guest timer range")
    assert(math.type(us)=="integer" and math.type(res)=="integer" and
           us>0 and us<=ms*1000 and res>0 and res<=ms*1000-us,
           "positive service-us and reserve-us must fit one period")
    local service,reserve=hz*us//1000000,hz*res//1000000
    local initial=options["initial-ticks"]
    if initial==nil then initial=service end
    assert(service>0 and reserve>0 and math.type(initial)=="integer" and initial>=0 and initial<=service,
           "initial-ticks must fit the service allowance")
    return systemReport(hz*ms//1000,service,reserve,initial)
end
api["refuel-system"]=function(report)
    assert(arch and not job,"connect a native guest and finish any supervisor first")
    assert(type(report)=="table" and math.type(report.boot)=="integer" and
           math.type(report.epoch)=="integer","pass the system-budget report to refuel")
    return systemReport(1,report.epoch,0,0,report.boot)
end
-- The desktop and network use one private control socket and one guest.
local retiredViews={clock=false,simulation=false}
-- Retain old names for delayed addressed operations. Only current
-- occupants appear in discovery.
local clients={clock=true,simulation=true}
local function displayReport(reply)
    local header,rows=reply:match("^([^\n]+)\n(.*)$")
    local problem=header:match("^launch%-error (.+)")
    if problem then error(problem,2) end
    assert(header~="occupied","surface already in use")
    local status,id,pid,blocked,online,session,epoch,ticket=header:match(
        "^(%a+) (%d+) (%d+) (%d) (%d+) (b%x+) (%d+) (%S+)$")
    assert(status,"invalid display request")
    local r={status=status,boot=session,pid=tonumber(pid),cpus=tonumber(online),actors={}}
    if id~="0" then r.attempt=tonumber(id) end
    if epoch~="0" then r.epoch=tonumber(epoch) end
    if ticket~="-" then r.ticket=ticket end
    if blocked=="1" then r.waiting=true end
    for name in pairs(retiredViews) do retiredViews[name]=nil end
    for name,state,surface,payer,us,frame,generation,cpu in rows:gmatch("([a-z0-9-]+) (%a+) (%S+) (%S+) (%d+) (%d+) (%d+) (%d+)") do
        local a={actor=name,boot=session,status=state,frame=tonumber(frame),generation=tonumber(generation)}
        if cpu~="0" then a["last-cpu"]=tonumber(cpu) end
        if not r.waiting then a.remaining_us=tonumber(us) end
        if state=="paused" then a["blocked-by"]="display" end
        if surface~="-" then a.surface=surface end
        if payer~="-" then a.sponsor=payer end
        r.actors[name]=a
        if name~="display" then
            retiredViews[name]=state=="retired"
            clients[name]=true
        end
    end
    return r
end
-- Keep the ledger result intact. A funded client can still be waiting
-- for the shared display, and a busy install may have the same cause.
local function drawingReply(r,receipt)
    local display=r.actors.display
    local recipient=r.actors[receipt.actor]
    if (recipient and recipient.status=="paused" and (r.status=="funded" or r.status=="active")) or
       (r.status=="busy" and display and (display.status=="exhausted" or display.status=="unfunded")) then
        receipt["blocked-by"]="display"
    end
    return receipt
end
local function desktop(...)
    return displayReport(displayRequest(table.concat({...}," ").."\n"))
end
local function addressed(op,actor,...)
    if type(actor)~="table" then return desktop(op,actor,...) end
    local generation=actor.generation
    assert(math.type(generation)=="integer" and generation>0,"invalid display generation")
    local args={op,label(actor.actor),...}
    args[#args+1]=label(actor.boot)
    args[#args+1]="g"..generation
    return desktop(table.unpack(args))
end
local function client(actor)
    if type(actor)=="table" then actor=actor.actor end
    assert(clients[actor],"unknown display client. Inspect (c.display) or use (c.start :name)")
    return actor
end
-- The owner can ask either running client to inspect its own input
-- page. Never derive this list from the hosted namespace or a profile.
local function inspect(actor,name)
    local request="inspect "..client(actor)..(name and " "..label(name) or "").."\n"
    local status,rows=displayRequest(request):match("^([^\n]+)\n(.*)$")
    local stopped=status:match("^refuel ([a-z0-9-]+)$")
    if stopped then error("guest discovery needs CPU credit for :"..stopped.." (c.help :refuel)",0) end
    assert(status=="ok","guest discovery unavailable ("..status..")")
    local out={}
    for key,unit,v,purpose in rows:gmatch("([%w-]+) ([%w/]+) (%d+) ([^\n]+)") do
        out[key]={kind="service",name=key,source="guest",actor=actor,access="read",
                  unit=unit,value=tonumber(v),purpose=purpose,example="(c.ask :"..actor.." :"..key..")"}
    end
    return out
end
function api.ask(actor,name)
    if type(actor)=="table" and name==nil and os.getenv("CADET_LIVE") then
        return api.get("outputs",actor)
    end
    assert(type(actor)=="string" and type(name)=="string","use (c.ask :clock :seconds)")
    local item=inspect(actor,name)[name]
    return item and item.value
end
function api.display(actor)
    local r=desktop("status")
    if actor then return (assert(r.actors[actor],"unknown display actor")) end
    return r
end
local function destination(bindings)
    local name=label(assert(bindings.surface,"bind a surface first"))
    assert(api.get(name,"kind")=="draw-v1","expected a drawing surface")
    return name
end
function api.present(actor)
    local name=destination(api.bindings(client(actor)))
    local reply=addressed("present",actor,name)
    assert(reply.status~="retired","display client retired. Use cadet.restart")
    if reply.status=="stale" then return "stale" end
    return reply.actors[client(actor)].surface
end
function api.restart(actor)
    client(actor)
    local r=addressed("restart",actor)
    if r.status=="bootstrap" then
        -- The original two boot images predate the collection mount.
        r=addressed("restart",actor,destination(api.bindings(client(actor))))
    end
    if r.status=="stale" then return {status=r.status} end
    local a=r.actors[client(actor)]
    return drawingReply(r,{status=r.status,actor=a.actor,boot=a.boot,generation=a.generation,
                           surface=a.surface,pid=r.pid,cpus=r.cpus})
end
function api.kill(actor)
    if actor=="sqlite" then return api.sql.kill() end
    client(actor)
    return addressed("kill",actor).status
end
function api.hide(actor)
    client(actor)
    return addressed("hide",actor).status
end
-- The printable record is a receipt. Possession of the original Lua
-- object selects a private ticket. Copies of its fields convey no rights.
local grants=setmetatable({},{__mode="k"})
local function milliseconds(ms)
    assert(math.type(ms)=="integer" and ms>=1 and ms<=250,"grant 1..250 milliseconds")
    return tostring(ms)
end
local function database(path)
    assert(type(path)=="string" and #path>0 and not path:find("%z"),"expected database path")
    return "'"..path:gsub("'","'\\''").."'"
end
local receipts=dofile("spaces/receipt_wire.lua")
local function deskBook(op,sponsor,ms,ref,epoch,actor,target)
    local reply=displayRequest(("book %d %s %d %s %d %s %d\n"):format(op,label(sponsor or "user"),
        ms or 0,ref and label(ref) or "-",epoch or 1,label(actor or "user"),target or 0))
    assert(reply~="invalid\n","invalid desktop account request")
    return (reply:gsub("%s+$",""))
end
local function desktopPath(path)
    return live and path==api.where().."/sponsors.raw"
end
local function ledgerCommand(op,sponsor,seen)
    if live and op=="forget-receipts" then return deskBook(11,sponsor,nil,nil,seen) end
    local command=("build/storage/store %s %s %s %s"):format(op,database(account_path()),label(sponsor),seen or "")
    local pipe=assert(io.popen(command,"r"))
    local result=pipe:read("l")
    assert(pipe:close() and result,"SQLite ledger operation failed")
    return result
end
local function ledgerEpoch(sponsor,seen)
    local live=os.getenv("CADET_LIVE")
    if seen==nil then
        if live then return assert(desktop("epoch",label(sponsor)).epoch) end
        return assert(tonumber(ledgerCommand("epoch",sponsor)))
    end
    assert(math.type(seen)=="integer" and seen>0,"expected a positive ledger epoch")
    return seen
end
api["ledger-epoch"]=function(sponsor) return ledgerEpoch(sponsor) end
api["forget-receipts"]=function(sponsor,seen)
    assert(math.type(seen)=="integer" and seen>0,"specify the closed generation to forget")
    local line=ledgerCommand("forget-receipts",sponsor,seen)
    if line:match("^%d") then return receipts.host(line) end
    local status,current=line:match("^(%a+) (%d+)$")
    return {status=assert(status),sponsor=sponsor,epoch=seen,generation=tonumber(current)}
end
api["compact-ledger"]=function(sponsor,seen)
    seen=ledgerEpoch(sponsor,seen)
    if not os.getenv("CADET_LIVE") then
        local status,epoch=ledgerCommand("compact",sponsor,seen):match("^(%a+) (%d+)$")
        return {status=assert(status),sponsor=sponsor,previous=seen,epoch=tonumber(epoch)}
    end
    local r=desktop("compact",label(sponsor),"e"..seen)
    return {status=r.status,sponsor=sponsor,previous=seen,epoch=r.epoch}
end
function api.reserve(sponsor,ms,ref,seen)
    ref=label(ref or new_id())
    seen=ledgerEpoch(sponsor,seen)
    local r=desktop("reserve",label(sponsor),milliseconds(ms),ref,"e"..seen)
    local receipt={status=r.status,sponsor=sponsor,ms=ms,ref=ref,epoch=seen,attempt=r.attempt}
    if r.ticket then
        grants[receipt]={sponsor=sponsor,ms=ms,ticket=r.ticket,epoch=seen}
    end
    return receipt
end
function api.give(actor,grant)
    local g=assert(grants[grant],"expected a reserved CPU grant")
    local name=type(actor)=="table" and actor.actor or actor
    assert(name=="display" or clients[name] or (live and netActors[name]),"choose a live actor")
    local r=addressed("give",actor,g.sponsor,tostring(g.ms),g.ticket,"e"..g.epoch)
    return drawingReply(r,{status=r.status,attempt=r.attempt,actor=name,waiting=r.waiting,epoch=g.epoch})
end
function api.surrender(grant)
    local g=assert(grants[grant],"expected a reserved CPU grant")
    local r=desktop("surrender",g.sponsor,tostring(g.ms),g.ticket,"e"..g.epoch)
    return {status=r.status,attempt=r.attempt,sponsor=g.sponsor,epoch=g.epoch}
end
function api.refuel(actor,sponsor,ms,ref,seen)
    local name=type(actor)=="table" and actor.actor or actor
    if name=="display" or clients[name] or (live and netActors[name]) then
        seen=ledgerEpoch(sponsor,seen)
        -- As with reserve, omitting the reference means a new request.
        if ref==nil then ref=new_id() end
        local r=addressed("grant",actor,label(sponsor),milliseconds(ms),label(ref),"e"..seen)
        if netActors[name] then
            local report=liveNetwork()
            return {actor=name,status=r.status,attempt=r.attempt,ref=ref,epoch=seen,sponsor=sponsor,
                    boot=report.boot,pending=report.pending,current=report.actors[name]}
        end
        return drawingReply(r,{status=r.status,attempt=r.attempt,actor=name,waiting=r.waiting,epoch=seen,ref=ref})
    end
    assert(seen==nil,"epochs require a live display grant")
    assert(arch and not job,"connect a native guest and finish any supervisor first")
    assert(actor=="nic" or actor=="ipv4" or actor=="udp" or actor=="application",
           "choose :nic, :ipv4, :udp or :application")
    assert(math.type(ms)=="integer" and ms>=1 and ms<=250 and ms*hz//1000<=0x7fffffff,
           "grant 1..250 milliseconds within the guest timer range")
    local r=exchange(network,actor,label(sponsor),ms,label(ref))
    if r.status=="system-blocked" then
        return {actor=actor,sponsor=sponsor,ref=ref,status=r.renewal,attempt=r.attempt,
                current={status=r.status},boot=r.boot}
    end
    return {actor=actor,sponsor=sponsor,ref=ref,status=r.status,attempt=r.attempt,
            current=r.actors[actor],boot=r.boot,pending=r.pending}
end
function api.udp(port,text)
    assert(live or (arch and not job),"start the live desktop or connect a native guest")
    assert(os.getenv("CADET_PAIR_ROLE")~="server","paired server answers incoming datagrams")
    if port==nil and text==nil then
        if live then return liveUDP() end
        return exchange(udp)
    end
    assert(math.type(port)=="integer" and (port==7000 or port==7001),"choose port 7000 or 7001")
    assert(type(text)=="string" and #text<=1472,"expected up to 1472 bytes")
    if live then return liveUDP(port,text) end
    return exchange(udp,port,text)
end
local keys={"units","rate"}
local function compile(text)
    local lua=require("fennel")["compile-string"](text,{allowedGlobals={}})
    local bytes=string.dump(assert(load(lua,"=fork","t",{})),true)
    assert(#bytes<=448,"compiled formula exceeds 448 bytes")
    return bytes
end

local function parseAccount(report,sponsor,lookup)
    if report:match("^%d") then return receipts.host(report) end
    local result={sponsor=sponsor,unit="ns",status=report:match("^status=(%a+)") or "ok"}
    for key,amount in report:gmatch("(%a+)=(%d+)") do result[key]=tonumber(amount) end
    result.outcome=report:match("outcome=([%a-]+)")
    if lookup then
        assert(result.outcome and result.generation,"missing receipt")
        result.unit=nil
    else assert(result.available,"missing balance") end
    return result
end
local function account(command,sponsor,lookup)
    local pipe=assert(io.popen(command,"r"))
    local report=pipe:read("a")
    assert(pipe:close(),"SQLite account operation failed")
    return parseAccount(report,sponsor,lookup)
end
local function deposit(sponsor,ms,id,path,seen,lookup,actor)
    assert(math.type(ms)=="integer" and ms>=1 and ms<=1000000000,"deposit 1..1000000000 milliseconds")
    if seen==nil then seen=1 end
    assert(math.type(seen)=="integer" and seen>0,"expected a positive ledger epoch")
    if desktopPath(path) then
        local r=parseAccount(deskBook(lookup and 8 or 6,sponsor,ms,id,seen,actor),sponsor,lookup)
        r.ref,r.epoch,r.ms=id,seen,ms
        return r
    end
    local op=lookup and "receipt" or "fund"
    local flag=lookup and "" or "--receipt "
    local r=account(("build/storage/store %s %s %s %d %s %s%d%s"):format(
        op,database(account_path(path)),label(sponsor),ms,label(id),flag,seen,
        lookup and "" or " "..label(actor or "user")),sponsor,lookup)
    r.ref,r.epoch,r.ms=id,seen,ms
    return r
end
function api.deposit(sponsor,ms,id,path,seen,actor) return deposit(sponsor,ms,id,path,seen,false,actor) end
local function reconcile(op,path,actor,sponsor,ms,ref,seen,target)
    if desktopPath(path) then
        return receipts.host(deskBook(9,sponsor,ms,ref,seen,actor,op=="receipt-status" and 6 or target))
    end
    local base=("build/storage/store %s %s %s "):format(op,database(account_path(path)),label(sponsor))
    if op=="receipt-status" then return account(base..seen,sponsor) end
    if op=="unacked" then return account(base..label(actor),sponsor) end
    local args=("%d %s %d %s"):format(ms,label(ref),seen,label(actor))
    if op=="ack" then args=args.." "..target end
    return account(base..args,sponsor)
end
function api.receipt(sponsor,ms,id,path,seen) return deposit(sponsor,ms,id,path,seen,true) end
function api.balance(sponsor,path)
    if desktopPath(path) then return parseAccount(deskBook(7,sponsor),sponsor) end
    return account(("build/storage/store balance %s %s"):format(database(account_path(path)),label(sponsor)),sponsor)
end

-- Export one consistent application revision while the REPL owns the Space.
-- The SQLite process receives the source and binary chunk over stdin.
function api.install(name,sponsor,ms,path)
    local formula=assert(api.formula(name,"total"),"define total first")
    label(sponsor)
    assert(math.type(ms)=="integer" and ms>=1 and ms<=250,"grant 1..250 milliseconds")
    local units,rate=api.get(name,"units"),api.get(name,"rate")
    assert(math.type(units)=="integer" and math.type(rate)=="integer","expected integer units and rate")
    local bytes=compile(formula.source)
    local command=("build/storage/store install %s %s %d %d %s %d"):format(
        database(path),label(name),units,rate,sponsor,ms)
    local pipe=assert(io.popen(command,"w"))
    local ok,err=pipe:write(string.pack("<s4s4",formula.source,bytes))
    local closed=pipe:close()
    assert(ok,err)
    assert(closed,"SQLite installation failed. Check the path and run ./storage/build.sh first")
    return name
end
local function image(path)
    local file=assert(io.open(path,"rb"))
    local bytes=file:read(65537)
    file:close()
    assert(bytes and #bytes<=65536,"expected a 1..65536 byte image")
    return bytes
end
function api.executable(name,machine,path)
    local key=keyname("elf-"..keyname(machine))
    local state=open(name).state()
    assert(state.room>0,"compact the program Space first")
    assert(not formulas.managed(state,key),"expected a plain executable slot")
    return api.put(name,key,save(image(path)))
end

-- Hosted paths and boot-image comparison only. Live start resolves in the guest.
local function resolve(name,env,machine)
    local deps={}
    local function field(space,key)
        local state=open(space).state()
        assert(not formulas.managed(state,key),"program selection needs ordinary records")
        deps["@"..space..":"..key]=inputs.version(state,key)
        return value(state.rows[key])
    end
    local requested=(env and field(env,"arch")) or field(name,"arch") or machine
    assert(requested==machine,"requested architecture does not match guest "..machine)
    local key="elf-"..machine
    local id=field(name,key)
    assert(type(id)=="string" and id:match("^elf%-%w%w%w%w%w%w$"),"missing "..key)
    if collection then return collection.object(id),deps,id end
    return image(api.where().."/."..id),deps,id
end

-- A program supplies code. Only the owner's actor namespace selects an
-- extra input. The issuer passes that selection to the guest compositor.
local sources={["local-time"]="seconds",["unix-time"]="epoch",gravity="gravity"}
local buildDirectory
local compiler=assert(loadfile("spaces/compiler.lua"))(api,open,write,inputs,formulas,save,image,database,collection)
local clientsAtBoot={
    {actor="clock",program="timepiece",input="local-time",surface="watch",payer="time"},
    {actor="simulation",program="drawing",input="gravity",surface="lab",payer="physics"}
}

-- A new guest boots with two known, unfunded images. Only pay them
-- automatically if they still match the owner's saved program and input.
local function presentBootImage(i,client)
    local b=api.bindings(client.actor)
    if b.program~=client.program or b.input~=client.input then return false end
    compiler.check(b.program)
    local bytes=resolve(b.program,b.env,"aarch64")
    if bytes~=image(buildDirectory.."/"..i..".elf") then return false end
    return api.present(client.actor)
end

local function mountPrograms(directory,seed,physics_ms)
    buildDirectory=directory
    compiler.mount(directory,seed)
    for name,key in pairs(sources) do
        seed(name,{kind="display-input",service=key})
    end
    for i,client in ipairs(clientsAtBoot) do
        seed(client.program,{arch="aarch64"})
        compiler.seed(client.program,i)
        seed(api.namespace(client.actor),{program=client.program,input=client.input})
        if physics_ms then
            seed(client.surface,{kind="draw-v1"})
            seed(api.namespace(client.actor),{surface=client.surface})
        end
    end
    -- Scripted consoles can drive their own grants and routes.
    if not physics_ms then return end
    local ledger=api.bindings("user").ledger
    local automatic=ledger and ledger.ledger=="desktop"
    local ref="boot-"..api.display("display").boot
    local function fund(actor,payer,ms)
        if not automatic then return end
        -- The initial deposit is idempotent across boots. Never top up
        -- an exhausted account or reuse a previous execution's grant.
        local account=api.deposit(payer,500,"initial",1)
        if account.status=="receipt-full" then account=api.balance(payer) end
        local amount=math.min(ms,account.available//1000000)
        if amount>0 and api.refuel(actor,payer,amount,ref).status=="funded" then return end
        print(":"..actor.." needs credit. Check (c.balance :"..payer..") and (c.help :refuel).")
    end
    if not automatic then print("Automatic grants paused. Check (c.resolve :user :ledger).") end
    fund("display","desktop",250)
    for i,client in ipairs(clientsAtBoot) do
        local ok,shown=pcall(presentBootImage,i,client)
        if ok and shown then
            fund(client.actor,client.payer,i==1 and 50 or physics_ms)
        else
            api.kill(client.actor)
            print(":"..client.actor.." paused. Check saved bindings and program before (c.start :"..client.actor..").")
        end
    end
end
function api.start(actor)
    assert(buildDirectory,"start ./display/terminal.sh --live")
    assert(label(actor)~="user" and actor~="display" and actor~="sqlite" and not netActors[actor],
           "choose a drawing actor name outside the reserved service names")
    local reply=displayRequest("start "..actor.."\n")
    local r=displayReport(reply)
    if r.status~="restarted" then return drawingReply(r,{actor=actor,status=r.status}) end
    local program,id,input=reply:match("\nloaded (%S+) (%S+) (%S+)")
    assert(program,"missing guest launch result")
    if input=="none" then input=nil end
    local a=r.actors[actor]
    return {status="started",actor=actor,boot=a.boot,generation=a.generation,
            surface=a.surface,program=program,image=id,input=input,pid=r.pid,cpus=r.cpus}
end

-- Apple Virtualization uses a separate, single-call Keel board. The
-- trusted launcher binds only a pixel sink, never a Drawterm file tree.
function api.draw(actor,theme)
    assert(not os.getenv("CADET_LIVE"),"live surfaces are reserved. Use cadet.present or start --demo")
    local slots=api.bindings(actor)
    assert(type(slots.surface)=="string","bind a surface to this actor first")
    local name=label(slots.surface)
    assert(api.get(name,"kind")=="draw-v1","expected a drawing surface")
    assert(type(slots.program)=="string","bind a painter program first")
    theme=theme or "dusk"
    assert(theme=="dusk" or theme=="night" or theme=="dawn","choose :dusk, :night or :dawn")
    local bytes=resolve(slots.program,slots.env,"aarch64")
    local pipe=assert(io.popen("python3 -B display/host.py "..name.." "..theme,"w"))
    local sent,err=pipe:write(bytes)
    local done=pipe:close()
    assert(sent,err)
    assert(done,"drawing failed. Check the display build, 9vz and Drawterm")
    return {surface=name,theme=theme,pixels=384*240}
end

-- Each installation gets its own image snapshot and sponsor reservation.
-- Pin the per-call deadline and role alongside the executable.
local function configure(scope,backup,program,sponsor,ms,deadline)
    assert(arch and not network_only,"connect :native for clerk and policy operations")
    assert(not job,"collect the supervisor first")
    local id,imageId="",nil
    if program~=nil then
        label(program)
        label(sponsor)
        assert(math.type(ms)=="integer" and ms>=1 and ms<=250,"grant 1..250 milliseconds")
        if deadline==nil then deadline=5 end
        assert(math.type(deadline)=="integer" and deadline>=1 and deadline<=250,
               "decision deadline 1..250 milliseconds")
        local bytes,_,image=resolve(program,nil,arch)
        imageId=image
        id=new_id()
        local source=string.pack("<s4",api.where())..program.." "..image
        local command=("build/storage/store stage %s '%%%s' %d %d %s %d %s >/dev/null"):format(
            database(ledger),id,deadline,2*scope+(backup and 1 or 0),sponsor,ms,id)
        local pipe=assert(io.popen(command,"w"))
        assert(pipe:write(string.pack("<s4s4",source,bytes)))
        assert(pipe:close(),"staging scheduler failed")
    else
        assert(sponsor==nil and ms==nil and deadline==nil,"omit all arguments to retire the scheduler")
    end
    local epoch,status,previous,at,live=exchange(policyControl,id,backup,scope)
    return {epoch=epoch,status=status,previous=previous,at=at,live=live,
            program=program,image=imageId,sponsor=sponsor,deadline_ms=deadline,backup=backup,
            cpu=scope>0 and scope-1 or nil}
end
function api.scheduler(...) return configure(0,false,...) end
function api.backup(...) return configure(0,true,...) end
local function cpuScope(cpu)
    assert(cpus and arch,"connect a native guest first")
    assert(math.type(cpu)=="integer" and cpu>=0 and cpu<cpus,"choose CPU 0.."..(cpus-1))
    return cpu+1
end
api["scheduler-on"]=function(cpu,...) return configure(cpuScope(cpu),false,...) end
api["backup-on"]=function(cpu,...) return configure(cpuScope(cpu),true,...) end

function api.schedulers(path)
    path=account_path(path)
    local file,err,code=io.open(path,"rb")
    if not file and code==2 then return {} end
    assert(file,err):close()
    local pipe=assert(io.popen(("build/storage/store schedulers %s %s"):format(
        database(path),database(api.where())),"r"))
    local fields={"epoch","sponsor","status","calls","spent","returned","frequency","charge_ns",
                  "at","live","previous","boot","deadline_ms","backup","failed_at","successor",
                  "last_ticks","took_over_from","promoted_at","scope","last_start","program","image"}
    local rows={}
    for line in pipe:lines() do
        local row={}
        local nextField=line:gmatch("%S+")
        for _,k in ipairs(fields) do
            local v=assert(nextField(),"incomplete scheduler listing")
            if k=="sponsor" or k=="status" or k=="program" or k=="image" then row[k]=v
            else row[k]=assert(tonumber(v),"invalid scheduler number") end
        end
        assert(not nextField(),"invalid scheduler listing")
        row.backup=row.backup==1
        row.cpu=row.scope>0 and row.scope-1 or nil
        row.scope=nil
        rows[#rows+1]=row
    end
    assert(pipe:close(),"cannot list schedulers")
    return rows
end

-- Pin one delegation, executable and worker destination. The reserved
-- prefix keeps supervisor attempts separate from recoverable clerk totals.
local function routing_receipt(j,epoch,status,asid,_,spent,left,at,charge)
    return {epoch=epoch,asid=asid,worker=j.policy.worker,decision=status,status=status,
            request=j.id,program=j.program,image=j.image,sponsor=j.sponsor,
            frequency=hz,spent=spent,returned=left,revoked_at=at,charge_ns=charge}
end
function api.supervise(actor,slot,target,sponsor,ms)
    assert(arch and not network_only,"connect :native for clerk and policy operations")
    assert(not job and not next(clerks),"collect pending results before supervising")
    label(slot)
    label(target)
    label(sponsor)
    assert(math.type(ms)=="integer" and ms>=1 and ms<=250,"grant 1..250 milliseconds")
    local b=api.bindings(actor)
    local policy=b[slot]
    assert(type(policy)=="table" and policy.slot=="work","expected a delegated work slot")
    assert(type(b.program)=="string","bind the supervisor's program Space first")
    local work=api.get(api.namespace(policy.worker),"work")
    local inside=false
    for _,name in ipairs(policy.targets) do if name==work then inside=true end end
    assert(inside,"worker is outside this grant")
    local bytes,deps,imageId=resolve(b.program,b.env,arch)
    local id=new_id()
    local packet=string.pack("c41c241",target,table.concat(policy.targets,"_"))
    local command=("build/storage/store stage %s '!%s' 0 0 %s %d %s >/dev/null"):format(
        database(ledger),id,sponsor,ms,id)
    local pipe=assert(io.popen(command,"w"))
    assert(pipe:write(string.pack("<s4s4",packet,bytes)))
    assert(pipe:close(),"staging supervisor failed")
    local j={routing=true,id=id,actor=actor,slot=slot,policy=policy,target=target,
             program=b.program,image=imageId,deps=deps,sponsor=sponsor,
             grantVersion=slotVersion(actor,slot),workVersion=slotVersion(policy.worker,"work"),
             codeVersion=slotVersion(actor,"program"),envVersion=slotVersion(actor,"env")}
    local out=routing_receipt(j,exchange(route,id))
    if out.status=="running" then
        j.epoch=out.epoch
        job=j
    end
    return out
end

local function finish_route(j)
    local revoked=slotVersion(j.actor,j.slot)~=j.grantVersion
    local changed=slotVersion(j.policy.worker,"work")~=j.workVersion or
                  slotVersion(j.actor,"program")~=j.codeVersion or
                  slotVersion(j.actor,"env")~=j.envVersion
    for key,version in pairs(j.deps) do
        local name,field=key:match("^@([^:]+):(.+)$")
        if inputs.external(name,field)~=version then changed=true end
    end
    local epoch,status,asid,choice,spent,left,at,charge=exchange(route,revoked or changed)
    job=nil
    assert(epoch==j.epoch and asid==4,"wrong supervisor response")
    local out=routing_receipt(j,epoch,status,asid,choice,spent,left,at,charge)
    -- A fast supervisor can have finished before the withdrawal arrived.
    -- Preserve its actual decision, but never publish through stale authority.
    if revoked or changed then
        out.status=revoked and "revoked" or "stale"
    elseif status=="allowed" then
        assert(j.policy.targets[choice]==j.target,"wrong work destination")
        out.work=api.bind(j.policy.worker,"work",j.target)
        out.status="redirected"
    end
    return out
end

local function prepare(name,key,sponsor,ms,text,program,env,machine)
    local s=open(name)
    assert(s.base,"choose a fork")
    keyname(key)
    assert(key~="units" and key~="rate","choose a separate output")
    label(sponsor)
    assert(math.type(ms)=="integer" and ms>=1 and ms<=250,"grant 1..250 milliseconds")
    local state=s.state()
    local def="_fn-"..key
    local formula=api.formula(name,key)
    local bytes,external,id
    if program then
        assert(not formula,"native output already has a stored formula")
        bytes,external,id=resolve(program,env,machine)
    else
        if formula then
            assert(not text,"omit source to use the saved formula")
            text=formula.source
        end
        assert(type(text)=="string","supply Fennel source or define the formula first")
        bytes=compile(text)
    end
    local args,dependencies={},{}
    for i,k in ipairs(keys) do
        local v=value(state.rows[k])
        assert(formulas.current(state,k) and math.type(v)=="integer","expected current integer "..k)
        args[i]=v
        dependencies[i]={}
        inputs.observe(dependencies[i],state,k)
    end
    return {s=s,key=key,dependencies=dependencies,target=inputs.version(state,key),
            program=program,external=external,image=id,definition=inputs.version(state,def),
            managed=formula~=nil,sponsor=sponsor},args,bytes
end
function api.submit(name,key,sponsor,ms,text)
    assert(not arch,"use cadet.spawn with the native guest")
    assert(hz,"connect a guest first")
    assert(not job,"collect the pending result first")
    local j,args,bytes=prepare(name,key,sponsor,ms,text)
    sequence=sequence+1
    local packet=string.pack("<i8i8i8i8i8",sequence,ms,args[1],args[2],#bytes)..bytes
    exchange(send,packet)
    j.grant,j.ticket=hz*ms//1000,sequence
    job=j
    return {ticket=sequence,space=name,output=key,sponsor=sponsor}
end

local function publish(j,result,mask,out)
    local state=j.s.state()
    local def="_fn-"..j.key
    local reads=j.external or {}
    if j.managed then reads[def]=j.definition end
    for i,deps in ipairs(j.dependencies) do
        if mask & (1<<(i-1))~=0 then
            for k,v in pairs(deps) do
                reads[k]=reads[k] and reads[k]~=v and "mixed" or v
            end
        end
    end
    local current=state.rows[j.key]
    if inputs.version(state,def)~=j.definition or not formulas.matches(state,reads) or reads[j.key] then
        out.status="stale"
    elseif j.operation and current and current.id==j.operation then
        out.status,out.value="already",result
    elseif inputs.version(state,j.key)~=j.target then
        out.status="stale"
    elseif state.room==0 then
        out.status="full"
    else
        write(j.s,j.key,result,current,j.operation,reads)
        out.status,out.value="stored",result
        formulas.refresh(j.s)
    end
    return out
end

local function collect_lua()
    local j=assert(job,"no pending result")
    local packet=exchange(receive)
    job=nil
    local ticket,status,result,mask,spent,left=string.unpack("<i8i8i8i8i8i8",packet)
    assert(ticket==j.ticket and spent>=0 and left>=0 and spent+left==j.grant and
           mask>=0 and mask<=3 and status>=0 and status<=2,"invalid guest response")
    local out={ticket=ticket,sponsor=j.sponsor,space=j.s.name,output=j.key,
               program=j.program,image=j.image,arch=arch,
               spent=spent,returned=left,frequency=hz}
    if status~=0 then
        out.status=status==1 and "exhausted" or "failed"
        return out
    end
    return publish(j,result,mask,out)
end

-- Capture both candidate input histories. The native read mask determines
-- which ones matter, possibly in a completely different REPL session.
local manifest="<s4s4s4s4s4s4s4"
local function stage(actor,sponsor,ms,ref,path,live,escrow)
    local b=api.bindings(actor)
    assert(type(b.work)=="string" and type(b.program)=="string" and
           (b.env==nil or type(b.env)=="string"),"bind work and program to Spaces, with an optional env Space")
    local j,args,bytes=prepare(b.work,"total",sponsor,ms,nil,b.program,b.env,"aarch64")
    local metadata=string.pack(manifest,j.program,j.image,j.target,j.definition,
        inputs.encode(j.external),inputs.encode(j.dependencies[1]),inputs.encode(j.dependencies[2]))
    -- Spawn requests have their own SQLite key. A later launch against
    -- the same fork must not supersede an uncollected receipt.
    local target=live and ("@"..label(ref)) or b.work
    local prefix=live and string.pack("<s4s4",api.where(),b.work) or string.pack("<s4",api.where())
    metadata=prefix..metadata
    local command=("build/storage/store stage %s %s %d %d %s %d %s"):format(
        database(path),target,args[1],args[2],sponsor,ms,label(ref))
    if escrow then
        command=("build/storage/store escrow %s %s %d %d '~%s' %d %s %s %s %s %s"):format(
            database(path),target,args[1],args[2],label(ref),ms,ref,label(actor),
            label(escrow.peer),label(sponsor),label(escrow.ref))
    end
    if live then command=command.." >/dev/null" end
    local pipe=assert(io.popen(command,"w"))
    local ok,err=pipe:write(string.pack("<s4s4",metadata,bytes))
    local closed=pipe:close()
    assert(ok,err)
    assert(closed,"staging failed. Use the same request ID only for identical work")
    return {space=b.work,request=ref,program=j.program,image=j.image,sponsor=sponsor}
end

function api.stage(actor,sponsor,ms,ref,path)
    return stage(actor,sponsor,ms,ref,path,false)
end

local function admit(ticket,batch)
    local ref=ticket.request
    ticket.ticket,ticket.arch,ticket.output,ticket.ledger=ref,arch,"total",ledger
    ticket.status=exchange(send,ref,batch)
    if ticket.status=="admitted" or ticket.status=="finished" then
        clerks[ref]={waiting=ticket.status=="admitted"}
    end
    return ticket
end

function api.spawn(actor,sponsor,ms,ref)
    assert(arch and not network_only,"connect :native for clerk and policy operations")
    assert(not job,"collect the pending result first")
    return admit(stage(actor,sponsor,ms,ref or new_id(),ledger,true),false)
end

-- Stage all version manifests before reserving any grant. A batch is a
-- scheduling barrier only. Every member retains its independent outcome.
api["spawn-all"]=function(requests,options)
    assert(arch and not network_only,"connect :native for clerk and policy operations")
    assert(not job,"collect the pending result first")
    assert(type(requests)=="table" and #requests>=1 and #requests<=8,"expected 1..8 requests")
    local delay,grace=0,0
    if options~=nil then
        assert(type(options)=="table","expected scheduling options")
        for k,v in pairs(options) do
            assert((k=="steal-ms" or k=="recovery-grace-ms") and
                   math.type(v)=="integer" and v>=1 and v<=250,
                   "expected steal-ms or recovery-grace-ms from 1 to 250")
            if k=="steal-ms" then delay=v else grace=v end
        end
    end
    local seen,tickets={},{}
    for i,r in ipairs(requests) do
        assert(type(r)=="table" and (#r==3 or #r==4),"expected [actor sponsor ms request?]")
        local ref=r[4] or new_id()
        assert(not seen[ref],"duplicate request ID in group")
        seen[ref]=true
        tickets[i]=stage(r[1],r[2],r[3],ref,ledger,true)
    end
    for _,t in ipairs(tickets) do admit(t,true) end
    exchange(send,"",true,delay,grace)
    return tickets
end

local function observations(encoded)
    local body,reads=inputs.split("versions"..encoded)
    assert(body=="versions" and reads,"bad version manifest")
    return reads
end
local function recover(name,ref,path)
    local live=name==nil
    local target=live and ("@"..label(ref)) or label(name)
    local command=("build/storage/store fetch %s %s %s"):format(database(path),target,label(ref))
    local pipe=assert(io.popen(command,"r"))
    local packet=pipe:read("a")
    assert(pipe:close(),"cannot fetch native request")
    local status,revision,rest=packet:match("^([a-z]+) (%d+)\n(.*)$")
    assert(status,"invalid ledger response")
    local out={status=status,space=name,request=ref,revision=tonumber(revision)}
    if live then
        local sponsor,spent,left,freq,ns,tail=rest:match("^([%w-]+) (%d+) (%d+) (%d+) (%d+)\n(.*)$")
        assert(sponsor,"invalid sponsor receipt")
        out.sponsor,out.ticket,out.arch,out.output=sponsor,ref,"aarch64","total"
        out.spent,out.returned,out.frequency,out.charge_ns=tonumber(spent),tonumber(left),tonumber(freq),tonumber(ns)
        -- A receipt must still identify its home reservation after a
        -- namespace rebind or revocation. Read the durable admission record.
        if tail:sub(1,5)=="loan " then
            local peer,actor,id,ms,body=tail:match("^loan ([%w-]+) ([%w-]+) ([%w-]+) (%d+)\n(.*)$")
            assert(peer,"invalid loan receipt")
            out.peer,out.actor,out.ref,out.ms=peer,actor,id,tonumber(ms)
            tail=body
        end
        if status=="fault" then out.status=out.spent==0 and "invalid-elf" or "failed" end
        local bootId,cpu,asid,started,finished,count,body=tail:match(
            "^run (%d+) (%d+) (%d+) (%d+) (%d+) (%d+)\n(.*)$")
        if bootId then
            out.boot,out.cpu,out.cpus,out.asid=tonumber(bootId),tonumber(cpu),tonumber(count),tonumber(asid)
            out.started,out.finished=tonumber(started),tonumber(finished)
            local slices,left={},out.spent
            out.steals,out.claim_misses=0,0
            while body:sub(1,6)=="slice " do
                local core,a,b,policy,x,y,src,gen,queued,miss,tail=body:match(
                    "^slice (%d+) (%d+) (%d+) (%d+) (%d+) (%d+) (%d+) (%d+) (%d+) (%d+)\n(.*)$")
                assert(core,"invalid slice receipt")
                a,b=tonumber(a),tonumber(b)
                core,src,miss=tonumber(core),tonumber(src),tonumber(miss)
                if src~=core then out.steals=out.steals+1 end
                -- Receipts can be reopened on a differently sized guest.
                local bits=miss
                while bits~=0 do
                    out.claim_misses=out.claim_misses+1
                    bits=bits & (bits-1)
                end
                local ticks=math.min(b-a,left)
                slices[#slices+1]={cpu=core,source=src,stolen=src~=core,miss_mask=miss,
                                   generation=tonumber(gen),queued_at=tonumber(queued),
                                   policy=tonumber(policy),started=a,finished=b,
                                   decision_start=tonumber(x),decision_end=tonumber(y),spent=ticks}
                left=left-ticks
                body=tail
            end
            if body:sub(1,6)=="fence " then
                local seq,g,c,a,b,leftAtFence,miss,retired,tail=body:match(
                    "^fence (%d+) (%d+) (%d+) (%d+) (%d+) (%d+) (%d+) (%d+)\n(.*)$")
                local resume=assert(slices[tonumber(seq)],"invalid recovery receipt")
                out.recovery={turn=tonumber(seq),generation=tonumber(g),cpu=tonumber(c),
                              started=tonumber(a),fenced=tonumber(b),remaining=tonumber(leftAtFence),
                              miss_mask=tonumber(miss),retired=retired=="1",resumed_on=resume.cpu}
                body=tail
            end
            if #slices>0 then
                assert(left==0,"incomplete slice receipt")
                out.slices=slices
                out.migrations=0
                for i=2,#slices do
                    if slices[i].cpu~=slices[i-1].cpu then out.migrations=out.migrations+1 end
                end
            end
        end
        rest=body or tail
    end
    if status~="published" then return out end
    local op,total,mask,charge,data=rest:match("^(native%-%x+) (%-?%d+) ([0-3]) (%d+)\n(.*)$")
    assert(op,"invalid receipt")
    local root,pos=string.unpack("<s4",data)
    assert(root==api.where(),"wrong Space collection")
    if live then
        name,pos=string.unpack("<s4",data,pos)
        out.space=name
    end
    local program,id,expected,def,ext,units,rate,last=string.unpack(manifest,data,pos)
    assert(last==#data+1,"bad version manifest")
    local s=open(name)
    assert(s.base,"choose the original work fork")
    out.program,out.image,out.charge_ns=program,id,tonumber(charge)
    if value(open(program).state().rows["elf-aarch64"])~=id then
        out.status="stale"
        return out
    end
    local j={s=s,key="total",operation=op,target=expected,definition=def,
             external=observations(ext),dependencies={observations(units),observations(rate)}}
    return publish(j,tonumber(total),tonumber(mask),out)
end

function api.recover(name,ref,path)
    return recover(label(name),ref,path)
end

function api.collect(ref,path)
    if not ref and job and job.routing then
        local result=job.result or finish_route(job)
        job=nil
        return result
    end
    if not ref and job then return collect_lua() end
    if not ref then
        ref=assert(next(clerks),"specify a request ID from cadet.jobs")
        assert(not next(clerks,ref),"multiple requests, pass a request ID to cadet.collect")
    end
    path=account_path(path)
    if clerks[ref] and ledger==path then
        if clerks[ref].waiting then exchange(receive,ref) end
        clerks[ref]=nil
    end
    return recover(nil,ref,path)
end

function api.jobs(path)
    path=account_path(path)
    local file,err,code=io.open(path,"rb")
    if not file and code==2 then return {} end
    assert(file,err):close()
    local pipe=assert(io.popen(("build/storage/store jobs %s %s"):format(
        database(path),database(api.where())),"r"))
    local rows={}
    for line in pipe:lines() do
        local ref,status,sponsor,ns,work=line:match("^([%w-]+) (%w+) ([%w-]+) (%d+) ([%w-]+)$")
        assert(ref,"invalid job listing")
        rows[#rows+1]={request=ref,status=status,sponsor=sponsor,charge_ns=tonumber(ns),space=work}
    end
    assert(pipe:close(),"cannot list native jobs")
    return rows
end

-- Called after durable removal. Acknowledge only once the guest has
-- rejected the outstanding commit. Keep the result for cadet.collect.
local function withdraw(actor,slot)
    if job and job.routing and not job.result and job.actor==actor and job.slot==slot then
        local result=finish_route(job)
        job={routing=true,result=result}
    end
end

local function endpoint(actor)
    local command=("build/storage/store endpoint %s %s"):format(database(account_path()),label(actor))
    local pipe=assert(io.popen(command,"r"))
    local peer=pipe:read("l")
    assert(pipe:close() and peer,"cannot read destination")
    return label(peer)
end
local function remote(actor,b)
    assert(arch and not network_only and not job,"connect :native for clerk and policy operations")
    assert(endpoint(actor)==b.peer,"wrong receiving ledger")
    return admit(stage(actor,b.sponsor,b.max_ms,b.ticket,ledger,true,b),false)
end
local function hostExists(path)
    local file,err,code=io.open(path,"rb")
    if not file and code==2 then return false end
    assert(file,err):close()
    return true
end
local function accounts()
    if live then
        local names={}
        while true do
            local page=deskBook(10,nil,nil,names[#names])
            local count=0
            for name in page:gmatch("%S+") do
                assert(not names[#names] or names[#names]<name,"invalid account cursor")
                names[#names+1]=label(name)
                count=count+1
            end
            if count<4 then return names end
        end
    end
    local path=account_path()
    if not hostExists(path) then return {} end
    local pipe=assert(io.popen("build/storage/store accounts "..database(path),"r"))
    local names={}
    for name in pipe:lines() do names[#names+1]=label(name) end
    assert(pipe:close(),"cannot list hosted accounts. Rebuild the storage worker")
    return names
end
local function connection()
    if hz then return network_only and "network" or arch and "native" or "lua" end
end
return withdraw,account_path,{endpoint=endpoint,issue=remote,id=new_id,reconcile=reconcile,
                              accounts=accounts,deskBook=deskBook,hostExists=hostExists,connection=connection,retiredViews=retiredViews,inspect=inspect,
                              spaceUDP=liveUDP,desktop=displayRequest,mountPrograms=mountPrograms}
