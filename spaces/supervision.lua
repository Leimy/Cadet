-- Trusted administration creates and revokes a routing grant. The sole
-- operation exported to a supervisor is a choice among approved names.
local api,open,write,label,exists,namespaceOf,grant,withdraw=...

local function allowed(targets,name)
    for _,target in ipairs(targets) do
        if name==target then return true end
    end
    return false
end

function api.delegate(supervisor,slot,worker,targets)
    local ns=api.namespace(supervisor)
    label(slot)
    assert(slot~="ledger","use cadet.grant-ledger for this slot")
    local source=namespaceOf(worker)
    assert(ns~=source,"choose a separate supervisor")
    assert(type(targets)=="table" and #targets>0,"supply a vector of work destinations")
    local names={}
    for i=1,#targets do
        local name=label(targets[i])
        assert(not allowed(names,name),"duplicate destination")
        open(name)
        names[i]=name
    end
    assert(allowed(names,api.get(source,"work")),"include the worker's current work binding")
    local token="route_"..worker.."_"..table.concat(names,"_")
    assert(#token<=240,"too many destinations for one binding")
    if not exists(ns) then api.new(ns) end
    local s=open(ns)
    local current=s.state().rows[slot]
    if current and current.value==token then return grant(current) end
    assert(not current or grant(current),"slot already holds a Space binding")
    if s.state().room==0 then api.compact(ns) end
    write(s,slot,token,current,nil,{},true)
    return grant(s.state().rows[slot])
end

function api.revoke(supervisor,slot)
    local ns=namespaceOf(supervisor)
    local s=open(ns)
    local policy=assert(grant(s.state().rows[label(slot)]),"no control grant for this slot")
    if s.state().room==0 then api.compact(ns) end
    local result=api.remove(ns,slot)
    if policy.slot=="work" then withdraw(supervisor,slot) end
    return result
end

-- A normal hosted callback inherits the REPL's globals and lexical
-- captures. For a limited slot run a fresh copy of a Lua function with
-- neither. Only pass scalar messages. Fennel compilation and the prompt
-- itself are still trusted. This is not OS process isolation.
local function limited(job,env,view,...)
    assert(type(job)=="function","expected a restricted function")
    for i=1,debug.getinfo(job,"u").nups do
        local name=debug.getupvalue(job,i)
        assert(name=="_ENV","pass scalar arguments instead of closing over locals")
    end
    for i=1,select("#",...) do
        local arg=select(i,...)
        assert(type(arg)=="string" or type(arg)=="boolean" or math.type(arg)=="integer",
               "only scalar arguments are allowed")
    end
    local fn=assert(load(string.dump(job),"=restricted","b",env))
    local thread=coroutine.create(fn)
    debug.sethook(thread,function() error("restricted instruction limit") end,"",10000)
    local ok,err=coroutine.resume(thread,view,...)
    debug.sethook(thread)
    assert(ok,err)
    assert(coroutine.status(thread)=="dead","incomplete request")
end

local function decide(job,...)
    local target
    local function put(slot,name)
        assert(slot=="work" and type(name)=="string","only work can be redirected")
        assert(not target,"choose one destination per call")
        target=name
    end
    local view=setmetatable({put=put},{__index=function()
        error("write-only supervisor slot. Use (n.put :work destination)",0)
    end})
    limited(job,{},view,...)
    assert(target,"expected a work destination")
    return target
end

-- Run the decision before touching a journal. Never expose the worker,
-- the grant, the selected Space, or a host function for opening a name.
local function supervise(policy,job,...)
    local target=decide(job,...)
    assert(allowed(policy.targets,target),"choose an approved work destination")
    local work=open(namespaceOf(policy.worker)).state().rows.work
    assert(work and allowed(policy.targets,work.value),"worker is outside this grant")
    api.bind(policy.worker,"work",target)
    return true
end

return supervise,limited
