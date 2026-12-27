-- Hosted formulas. Source and results are separate versioned rows. A result
-- includes the source version in its reads, so replay at any cut is safe.
-- Only explicit grants in this process can schedule a computation.
local api,open,write,value,keyname,label,inputs=...
local M={}
local function definition(key) return "_fn-"..key end
-- Manual results are reviewable draft values. Their definition travels
-- through a fork, but the owner's grant never does.
local function manual(key) return "_calc-"..key end
function M.manual(state,key) return state.rows[manual(key)] end
local function source(row)
    return (row.value:gsub("..",function(h) return string.char(tonumber(h,16)) end))
end
local function compile(text)
    local lua=require("fennel")["compile-string"](text,{allowedGlobals={}})
    return assert(load(lua,"=Space formula","t",{}))
end

function M.managed(state,key)
    return state.rows[definition(key)]~=nil
end
-- Observations include transitive reads. A definition installed over a
-- formerly ordinary input also invalidates readers of the old value.
local function matches(state,reads)
    for dep,v in pairs(reads) do
        if dep=="*" then
            for k in pairs(state.rows) do if not reads[k] then return false end end
        elseif inputs.version(state,dep)~=v or
               (M.managed(state,dep) and not reads[definition(dep)]) or
               (M.manual(state,dep) and not reads[manual(dep)]) then
            return false
        end
    end
    return true
end
M.matches=matches
local function fresh(state,key)
    local def=state.rows[definition(key)] or M.manual(state,key)
    if not def then return true end
    local r=state.rows[key]
    return r and r.reads and r.reads[def.key]==def.version and matches(state,r.reads)
end

-- Keep the last manual result visible for comparison, even when stale.
function M.current(state,key)
    return not M.managed(state,key) or fresh(state,key)
end

local exhausted={}
local function evaluate(state,key,grant)
    local reads,observed={},{}
    inputs.observe(reads,state,grant.id)
    local function get(k)
        keyname(k)
        assert(k~=key,"formula cannot read its own output")
        observed[k]=inputs.version(state,k)
        observed[definition(k)]=inputs.version(state,definition(k))
        observed[manual(k)]=inputs.version(state,manual(k))
        assert(fresh(state,k),"pending input: "..k)
        inputs.observe(reads,state,k)
        return value(state.rows[k])
    end
    local worker=coroutine.create(function()
        local fn=grant.chunk()
        assert(type(fn)=="function","expected a Fennel function")
        return fn({get=get})
    end)
    -- Charge each Lua instruction in the invocation, including the view.
    -- The hook itself, compilation and journal I/O are host overhead.
    debug.sethook(worker,function()
        if grant.left==0 then error(exhausted) end
        grant.left=grant.left-1
        grant.spent=grant.spent+1
    end,"",1)
    grant.runs=grant.runs+1
    local ok,result=coroutine.resume(worker)
    debug.sethook(worker)
    if not ok or result==nil or coroutine.status(worker)~="dead" or
       not matches(state,reads) then
        grant.failed=observed
        if result==exhausted then grant.reason="exhausted"
        elseif not ok then grant.reason=tostring(result)
        elseif result==nil then grant.reason="formula returned nil"
        else grant.reason="inconsistent inputs" end
        return
    end
    return result,reads
end

-- A successful write can wake another formula. Failed attempts sleep until
-- a direct input changes or the sponsor adds credit. Pending inputs cannot
-- be consumed, so a cycle stalls instead of repeatedly charging its members.
local function changed(state,observed)
    if not observed then return true end
    for k,v in pairs(observed) do
        if inputs.version(state,k)~=v then return true end
    end
    return false
end
function M.refresh(s)
    if not s.grants then return end
    local keys={}
    for k in pairs(s.grants) do keys[#keys+1]=k end
    -- In the previous successful evaluation order each input precedes
    -- its consumers. Avoid paying for a blocked attempt on known chains.
    local rows=s.state().rows
    table.sort(keys,function(a,b)
        local x,y=rows[a] and rows[a].n or 0,rows[b] and rows[b].n or 0
        if x~=y then return x<y end
        return a<b
    end)
    local progress
    repeat
        progress=false
        local state=s.state()
        if state.room==0 then return end
        for _,k in ipairs(keys) do
            local g=s.grants[k]
            if not g.manual and g.left>0 and not M.current(state,k) and changed(state,g.failed) then
                g.reason,g.failed=nil,nil
                local result,reads=evaluate(state,k,g)
                if reads then
                    local ok,err=pcall(write,s,k,result,state.rows[k],nil,reads)
                    if ok then progress=true
                    else g.reason,g.failed=tostring(err),{} end
                    if s.state().room==0 then return end
                end
            end
        end
    until not progress
end

function api.formula(name,key)
    local s=open(name)
    local state=s.state()
    if not key then
        local names={}
        for k in pairs(state.rows) do
            local target=k:match("^_fn%-(.+)$") or k:match("^_calc%-(.+)$")
            if target then names[#names+1]=target end
        end
        table.sort(names)
        return names
    end
    local def=state.rows[definition(keyname(key))] or M.manual(state,key)
    if not def then return nil end
    local g=s.grants and s.grants[key]
    local mode=M.manual(state,key) and "manual" or "auto"
    local status=g and g.reason and (g.left==0 and "exhausted" or "failed")
        or fresh(state,key) and "current" or not g and "unfunded"
        or g.left==0 and "exhausted" or state.room==0 and "full" or mode=="manual" and "ready" or "failed"
    return {source=source(def),mode=mode,version=def.version,status=status,last=value(state.rows[key]),
            sponsor=g and g.sponsor,left=g and g.left or 0,spent=g and g.spent or 0,
            runs=g and g.runs or 0,reason=g and g.reason}
end
function api.define(name,key,text,mode)
    local s=open(name)
    keyname(key)
    assert(mode==nil or mode=="manual","use :manual or omit the mode")
    local id=mode and manual(key) or definition(key)
    assert(not s.state().rows[mode and definition(key) or manual(key)],"undefine before switching formula modes")
    assert(type(text)=="string" and #text>0 and #text<=120,"expected 1..120 bytes of Fennel source")
    compile(text) -- check compilation before replacing the previous definition
    local encoded=text:gsub(".",function(c) return ("%02x"):format(c:byte()) end)
    write(s,id,encoded,s.state().rows[id],nil,{})
    if s.grants then s.grants[key]=nil end
    return api.formula(name,key)
end
function api.fund(name,key,sponsor,amount)
    local s=open(name)
    local state=s.state()
    local def=assert(state.rows[definition(keyname(key))] or M.manual(state,key),"define a formula first")
    label(sponsor)
    assert(math.type(amount)=="integer" and amount>0,"expected a positive instruction grant")
    s.grants=s.grants or {}
    local g=s.grants[key]
    assert(not g or g.sponsor==sponsor,"another sponsor owns this grant")
    assert(amount<=1000000-(g and g.left or 0),"maximum balance is 1000000 instructions")
    g=g or {sponsor=sponsor,left=0,spent=0,runs=0,chunk=compile(source(def)),
            id=def.key,version=def.version,manual=def.key==manual(key)}
    assert(g.version==def.version,"definition changed")
    g.left,g.failed,g.reason=g.left+amount,nil,nil
    s.grants[key]=g
    if not g.manual then M.refresh(s) end
    return api.formula(name,key)
end
function api.recompute(name,key)
    local s=open(name)
    local state=s.state()
    local def=assert(M.manual(state,keyname(key)),"expected a manual formula")
    local g=s.grants and s.grants[key]
    assert(g and g.manual and g.version==def.version and g.left>0,"fund this formula in this Space first")
    assert(state.room>0,"compact before recomputing")
    g.reason,g.failed=nil,nil
    local before=g.spent
    local result,reads=evaluate(state,key,g)
    if reads then
        local ok,err=pcall(write,s,key,result,state.rows[key],nil,reads)
        if ok then M.refresh(s) else g.reason=tostring(err) end
    end
    local report=api.formula(name,key)
    report.charged=g.spent-before
    return report
end
function api.undefine(name,key)
    local s=open(name)
    local state=s.state()
    local id=M.manual(state,keyname(key)) and manual(key) or definition(key)
    local def=assert(state.rows[id],"no formula")
    local row=state.rows[key]
    assert(state.room>=(row and 2 or 1),"compact before removing formula")
    -- Delete the cached value first. A restart between writes must never
    -- expose a stale cache as an ordinary value.
    if row then write(s,key,nil,row,nil,{}) end
    write(s,id,nil,def,nil,{})
    if s.grants then s.grants[key]=nil end
    M.refresh(s)
    return key
end
return M
