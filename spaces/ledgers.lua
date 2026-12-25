-- Hosted namespace policy. Each journal row records one authority.
-- Only the trusted owner may install a grant, including a remote reservation.
local M={}
local live=os.getenv("CADET_LIVE")
local function backendName(name)
    -- Old desktop collections stored the default endpoint as "host".
    if live and name=="host" then return "desktop" end
    return name
end
local bits={balance=1,deposit=2,spend=4}
function M.decode(token)
    local peer,ticket,sponsor,ref,ms=token:match("^loan_([a-z0-9-]+)_([a-z0-9-]+)_([a-z0-9-]+)_([a-z0-9-]+)_(%d+)$")
    if peer then
        return {kind="ledger",ledger="remote",peer=peer,ticket=ticket,sponsor=sponsor,
                ref=ref,max_ms=tonumber(ms),recipient="self",rights={spend=true}}
    end
    local backend=token:match("^ledger_(%a+)_owner$")
    if backend then
        return {kind="ledger",ledger=backendName(backend),rights={balance=true,deposit=true,spend=true}}
    end
    local name,payer,mask,max,target=token:match("^ledger_(%a+)_([a-z0-9-]+)_(%d)_(%d+)_([a-z0-9-]+)$")
    if not name then return end
    local rights={}
    for right,bit in pairs(bits) do
        if tonumber(mask)&bit~=0 then rights[right]=true end
    end
    return {kind="ledger",ledger=backendName(name),sponsor=payer,rights=rights,
            max_ms=max~="0" and tonumber(max) or nil,recipient=target~="none" and target or nil}
end

function M.install(api,open,write,label,exists,namespaceOf,limited,accountPath,caller,bridge)
    local host={deposit=api.deposit,receipt=api.receipt,balance=api.balance,refuel=api.refuel,spawn=api.spawn}
    local sql={deposit=api.sql.deposit,receipt=api.sql.receipt,balance=api.sql.balance,refuel=api.sql.refuel}
    local default=api.where().."/sponsors.sqlite"
    local function owner()
        assert(caller()=="user","collection owner only")
    end
    local function lookup(actor)
        local s=open(namespaceOf(actor))
        local row=s.state().rows.ledger
        local b=row and M.decode(row.value)
        assert(b and (b.ledger=="host" or b.ledger=="desktop" or b.ledger=="sql" or b.ledger=="remote"),"no ledger capability for "..actor)
        assert((actor=="user")==(b.sponsor==nil),"wrong ledger principal")
        return b,row.version
    end
    local function path(b)
        if b.ledger=="desktop" then return api.where().."/sponsors.raw" end
        if b.ledger=="sql" then return api.where().."/sqlite.raw" end
        return b.sponsor and default or accountPath()
    end

    -- This is the owner console's inspection operation for all slot types.
    function api.resolve(actor,slot)
        local ns=namespaceOf(actor)
        local row=open(ns).state().rows[label(slot)]
        if not row then return nil end
        local dest=api.get(ns,slot)
        local r
        if type(dest)=="string" then
            r={kind="space",target=dest,path=api.where(dest).directory}
        elseif dest.kind=="ledger" then
            r=lookup(actor)
            if r.ledger~="remote" then r.path=path(r) end
            r.target=r.ticket or r.ledger
            if r.recipient=="self" then r.recipient=actor end
        else
            r={kind="route",target=api.namespace(dest.worker),field=dest.slot,targets=dest.targets}
        end
        r.actor,r.namespace,r.slot,r.version,r.collection=actor,ns,slot,row.version,api.where()
        return r
    end

    local function save(actor,token)
        local ns=api.namespace(actor)
        if not exists(ns) then api.new(ns) end
        local s=open(ns)
        local row=s.state().rows.ledger
        assert(not row or M.decode(row.value),"ledger slot already in use")
        if not row or row.value~=token then
            if s.state().room==0 then api.compact(ns) end
            write(s,"ledger",token,row,nil,{},true)
        end
        return api.resolve(actor,"ledger")
    end
    api["bind-ledger"]=function(actor,backend)
        owner()
        assert(actor=="user","only the owner can select a ledger. Use cadet.grant-ledger for a clerk")
        backend=backendName(backend)
        assert(backend=="host" or backend=="sql" or (live and backend=="desktop"),
               live and "choose :desktop or :sql" or "choose :host or :sql")
        return save(actor,"ledger_"..backend.."_owner")
    end
    api["grant-ledger"]=function(actor,payer,rights,max,target)
        owner()
        assert(label(actor)~="user","choose a separate actor")
        label(payer)
        local b=lookup("user")
        assert(b.ledger~="host" or path(b)==default,"delegate from the collection's own ledger")
        assert(type(rights)=="table" and #rights>0,"supply a vector of ledger rights")
        local mask=0
        for _,right in ipairs(rights) do
            local bit=assert(bits[right],"choose :balance, :deposit or :spend")
            assert(mask&bit==0,"duplicate ledger right")
            mask=mask|bit
        end
        if mask&bits.spend~=0 then
            if max==nil then max=250 end
            assert(math.type(max)=="integer" and max>=1 and max<=250,"choose 1..250 ms per grant")
            if b.ledger=="desktop" then
                error("pass an affine reservation to give on the live desktop")
            elseif b.ledger=="host" then
                assert(target==nil,"a native clerk can only sponsor itself")
                target="self"
            else
                assert(target=="sqlite" or target=="driver","choose :sqlite or :driver for this SQL grant")
            end
        else
            assert(max==nil and target==nil,"only spend takes a limit and recipient")
        end
        return save(actor,table.concat({"ledger",b.ledger,payer,mask,max or 0,target or "none"},"_"))
    end

    -- Only the paired owner consoles exchange these messages. Labels and
    -- tickets correlate requests. SSH authenticates the other console.
    function api.endpoint(actor)
        owner()
        return bridge.endpoint(label(actor))
    end
    local function sqlOwner()
        owner()
        assert(lookup("user").ledger=="sql","select the guest ledger first")
    end
    local function amount(ms)
        assert(math.type(ms)=="integer" and ms>=1 and ms<=250,"choose 1..250 ms")
        return ms
    end
    function api.lend(payer,ms,ref,peer,actor)
        sqlOwner()
        local t={peer=label(peer),actor=label(actor),ticket=bridge.id()}
        return bridge.book(10,label(payer),amount(ms),label(ref),t)
    end
    function api.loan(payer,ref)
        sqlOwner()
        return bridge.book(12,label(payer),0,label(ref),{})
    end
    function api.settle(t)
        sqlOwner()
        label(t.peer); label(t.actor); label(t.ticket)
        for _,k in ipairs({"spent","returned","frequency"}) do
            assert(math.type(t[k])=="integer" and t[k]>=0,"missing receipt field "..k)
        end
        return bridge.book(11,label(t.sponsor),amount(t.ms),label(t.ref),t)
    end
    function api.accept(t)
        owner()
        assert(label(t.actor)~="user" and t.peer==api.endpoint(t.actor),"wrong receiving actor")
        assert((t.status=="reserved" or t.status=="duplicate") and not t.frequency,"expected an open reservation")
        assert(label(t.ticket):match("^job%-%x+$") and #t.ticket==36,"bad ticket")
        return save(t.actor,table.concat({"loan",t.peer,t.ticket,label(t.sponsor),label(t.ref),amount(t.ms)},"_"))
    end

    local function authorize(actor,op,payer)
        local b=lookup(actor)
        assert(b.rights[op],"ledger right denied: "..op)
        assert(not b.sponsor or b.sponsor==payer,"wrong sponsor for this grant")
        return b
    end
    -- A console receipt may come from an explicit hosted database. Keep
    -- its location private and never redirect an ACK to a different file.
    local locations=setmetatable({},{__mode="k"})
    local function account(actor,op,payer,ms,ref,override,seen)
        label(payer)
        local b=authorize(actor,op=="receipt" and "deposit" or op,payer)
        if override~=nil then
            assert(actor=="user","ledger path is owner-only")
            assert(not live,"use the bound ledger on the live desktop")
            -- Explicit paths are the original hosted administration API.
            b.ledger="host"
        end
        local result
        if op=="deposit" or op=="receipt" then
            if b.ledger~="sql" then result=host[op](payer,ms,ref,override or path(b),seen,actor)
            else result=sql[op](payer,ms,ref,seen,actor) end
        elseif b.ledger~="sql" then result=host.balance(payer,override or path(b))
        else result=sql.balance(payer) end
        if not b.rights.balance then
            result={status=result.status,epoch=result.epoch,ref=result.ref,ms=ms,outcome=result.outcome}
        end
        if actor=="user" and b.ledger=="host" and op~="balance" then
            locations[result]=override or path(b)
        end
        result.ledger,result.sponsor=b.ledger,payer
        return result
    end
    -- Always derive the principal from dispatch. A printed receipt
    -- identifies the transaction but conveys no acknowledgement rights.
    local targets={committed=2,["not-committed"]=3,conflict=4}
    local function reconcile(actor,op,payer,ms,ref,seen,outcome,override)
        local b=authorize(actor,"deposit",label(payer))
        if override~=nil then
            assert(actor=="user","ledger path is owner-only")
            assert(not live,"use the bound ledger on the live desktop")
            b.ledger="host"
        end
        local target=1
        if op~="unacked" then
            label(ref)
            assert(math.type(ms)=="integer" and ms>=1 and ms<=1000000000,"expected deposit in ms")
            assert(math.type(seen)=="integer" and seen>0,"specify the original generation")
            target=op=="track" and 5 or assert(targets[outcome or "committed"],"expected a final outcome")
        end
        local r
        if b.ledger~="sql" then r=bridge.reconcile(op,override or path(b),actor,payer,ms,ref,seen,target)
        else r=bridge.grants.reconcile(actor,payer,ms,ref,seen,target) end
        r.sponsor,r.ledger=payer,b.ledger
        if not b.rights.balance then r.generation=nil end
        return r
    end
    function api.ack(payer,ms,ref,seen,outcome)
        if type(payer)=="table" then
            local r=payer
            local actor=caller()
            assert(r.ledger==lookup(actor).ledger and targets[r.outcome],"expected a final receipt on this ledger")
            local location=actor=="user" and locations[r] or nil
            return reconcile(actor,"ack",r.sponsor,r.ms,r.ref,r.epoch,r.outcome,location)
        end
        return reconcile(caller(),"ack",payer,ms,ref,seen,outcome)
    end
    api["receipt-status"]=function(payer,seen)
        owner()
        local b=authorize("user","deposit",label(payer))
        assert(math.type(seen)=="integer" and seen>0,"specify the original generation")
        local r
        if b.ledger~="sql" then r=bridge.reconcile("receipt-status",path(b),"user",payer,nil,nil,seen)
        else r=bridge.grants.reconcile("user",payer,nil,nil,seen,6) end
        r.sponsor,r.ledger=payer,b.ledger
        return r
    end
    function api.unacked(payer,override)
        return reconcile(caller(),"unacked",payer,nil,nil,nil,nil,override)
    end
    api["track-deposit"]=function(payer,ms,ref,seen)
        return reconcile(caller(),"track",payer,ms,ref,seen)
    end
    for _,op in ipairs({"deposit","receipt"}) do
        api[op]=function(payer,ms,ref,override,seen)
            if type(override)=="number" and seen==nil then seen,override=override,nil end
            return account(caller(),op,payer,ms,ref,override,seen)
        end
    end
    function api.bookkeeper()
        owner()
        assert(lookup("user").ledger=="desktop","select the live desktop ledger")
        local hz,left,recoveries=bridge.deskBook(14):match("^(%d+) (%d+) (%d+)$")
        return {source="guest",frequency=tonumber(hz),remaining_ticks=tonumber(left),
                recovery_grants=tonumber(recoveries),reserve_ms=250}
    end
    function api.balance(payer,override)
        return account(caller(),"balance",payer,nil,nil,override)
    end
    -- Only the owner can draw from a sponsor or retire a whole epoch.
    -- A holder can pass a particular reservation to give/surrender without
    -- acquiring the owner's ledger binding or any deposit authority.
    for _,name in ipairs({"ledger-epoch","compact-ledger","forget-receipts","reserve"}) do
        local method=api[name]
        api[name]=function(payer,...)
            owner()
            local b=authorize("user","spend",payer)
            if b.ledger=="sql" then return bridge.grants[name](payer,...) end
            return method(payer,...)
        end
    end
    -- Possession pins the issuing ledger, even after a namespace rebind.
    local give,surrender=api.give,api.surrender
    function api.give(target,g)
        if bridge.grants.owns(g) then return bridge.grants.give(target,g) end
        return give(target,g)
    end
    function api.surrender(g)
        if bridge.grants.owns(g) then return bridge.grants.surrender(g) end
        return surrender(g)
    end
    function api.refuel(target,payer,ms,ref,epoch)
        owner()
        local b=authorize("user","spend",payer)
        if b.ledger=="sql" then return sql.refuel(target,payer,ms,ref,epoch) end
        return host.refuel(target,payer,ms,ref,epoch)
    end
    local function spend(actor,ms,ref)
        local b=lookup(actor)
        assert(b.sponsor and b.rights.spend,"expected a delegated spend right")
        assert(math.type(ms)=="integer" and ms>=1 and ms<=b.max_ms,"over per-grant limit")
        label(ref)
        if b.ledger=="remote" then
            assert(ref==b.ref and ms==b.max_ms,"loan covers one exact request")
            return bridge.issue(actor,b)
        end
        if b.ledger=="sql" then return sql.refuel(b.recipient,b.sponsor,ms,ref) end
        assert(b.ledger~="desktop","use an affine reservation on the live desktop")
        assert(accountPath()==path(b),"native guest is using a different ledger")
        return host.spawn(actor,b.sponsor,ms,ref)
    end
    function api.spend(actor,ms,ref)
        assert(caller()=="user" or caller()==actor,"cannot spend another actor's grant")
        return spend(actor,ms,ref)
    end

    -- The native spawn protocol reserves in the hosted worker's database.
    -- A SQL selection must never accidentally debit a same-named host account.
    for _,name in ipairs({"spawn","spawn-all","supervise"}) do
        local method=api[name]
        api[name]=function(...)
            owner()
            assert(lookup("user").ledger=="host","native launch requires the hosted ledger")
            return method(...)
        end
    end
    -- The ordinary console can still explicitly administer either machine.
    -- Do not lend these bypasses to a hosted work callback.
    for _,name in ipairs({"deposit","receipt","balance","refuel","fund"}) do
        local method=api.sql[name]
        if name=="deposit" then
            api.sql[name]=function(payer,ms,ref,seen) owner(); return method(payer,ms,ref,seen,"user") end
        else
            api.sql[name]=function(...) owner(); return method(...) end
        end
    end
    for _,name in ipairs({"stage","scheduler","scheduler-on",
                          "backup","backup-on","revoke"}) do
        local method=api[name]
        api[name]=function(...) owner(); return method(...) end
    end

    -- A limited callback can propose one scalar request. Run no account
    -- code inside it. A failure, second request or timeout has no effects.
    return function(actor,job,...)
        local b,version=lookup(actor)
        local op,args
        local function propose(action,...)
            assert(not op,"one ledger operation per call")
            local credit=action=="deposit" or action=="receipt"
            local count=action=="spend" and 2 or credit and 3 or 1
            if credit and select("#",...)==4 then count=4 end
            if action=="track" or action=="ack" then count=4 end
            if action=="ack" and select("#",...)==5 then count=5 end
            assert(select("#",...)==count,"wrong number of ledger arguments")
            op,args=action,table.pack(...)
        end
        local view={
            spend=function(...) propose("spend",...) end,
            balance=function(...) propose("balance",b.sponsor,...) end,
            receipt=function(...) propose("receipt",b.sponsor,...) end,
            ack=function(...) propose("ack",b.sponsor,...) end,
            unacked=function(...) propose("unacked",b.sponsor,...) end,
            ["track-deposit"]=function(...) propose("track",b.sponsor,...) end,
            deposit=function(...) propose("deposit",b.sponsor,...) end
        }
        local facade={
            spend=view.spend,
            balance=function(...) propose("balance",...) end,
            receipt=function(...) propose("receipt",...) end,
            ack=function(...) propose("ack",...) end,
            unacked=function(...) propose("unacked",...) end,
            ["track-deposit"]=function(...) propose("track",...) end,
            deposit=function(...) propose("deposit",...) end
        }
        limited(job,{cadet=facade},view,...)
        assert(op,"expected a ledger operation")
        local _,current=lookup(actor)
        assert(current==version,"ledger binding changed")
        if op=="spend" then return spend(actor,args[1],args[2]) end
        if op=="ack" or op=="unacked" or op=="track" then return reconcile(actor,op,table.unpack(args)) end
        return account(actor,op,args[1],args[2],args[3],nil,args[4])
    end
end
return M
