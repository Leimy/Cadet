-- Rows are immutable. The server and replicas replace references, so a
-- frozen list can be copied one row at a time while current values change.
local inputs=dofile("spaces/inputs.lua")
local function decimal(s)
    local n=tonumber(s)
    if math.type(n)=="integer" and n>=0 and tostring(n)==s then return n end
end
local function positive(s)
    return decimal(s) and s~="0"
end
local function decode(body)
    local op,action,key,rest=body:match("^v2 ([%w-]+) (%a+) ([%w_-]+) (.+)$")
    if op then
        local version,value,birth
        if action=="Create" then
            birth,value=rest:match("^(%d+) (.+)$")
            if not positive(birth) then return end
        elseif action=="Change" then version,value=rest:match("^(%d+%-%d+) (.+)$")
        elseif action=="Delete" then version=rest:match("^(%d+%-%d+)$")
        else return end
        if action~="Create" and not version then return end
        if value and not value:match("^[%w%-_]+$") then return end
        return op,action,nil,key,version,value,decimal(birth)
    end
    -- Keep the original saved-report format readable.
    local id,owner,ticks=body:match("^Recovered ([%w-]+) ([23]) (%d+)$")
    if id and positive(ticks) then return id,"Recovered",owner end
    local key,kind,data=body:match("^v1 ([%w-]+) (%a+) (.+)$")
    if kind=="Stopped" and positive(data) then
        return key,kind
    elseif kind=="Installed" and data:match("^[23]$") then
        return key,kind,data
    elseif kind=="Recovered" then
        local sponsor,cost,hz=data:match("^([23]) (%d+) (%d+)$")
        if sponsor and positive(cost) and positive(hz) then return key,kind,sponsor end
    end
end

local function row(g,n,body)
    local payload,reads=inputs.split(body)
    if not payload then return end
    local id,kind,owner,key,base,value,birth=decode(payload)
    if not id or (birth and g~=birth) then return end
    return {g=g,n=n,body=body,id=id,kind=kind,owner=owner,key=key or "@"..id,
            version=g.."-"..n,base=base,value=value,reads=reads}
end
local function check(rows,r)
    local old=rows[r.key]
    if r.base then
        if not old then return "deleted" end
        if old.version~=r.base then return "changed" end
    elseif old then
        if r.owner or r.kind=="Stopped" then
            if old.body==r.body then return "seen "..old.n end
        end
        return "conflict"
    end
end
local function apply(rows,r)
    assert(not check(rows,r))
    if r.kind=="Delete" then rows[r.key]=nil else rows[r.key]=r end
end
local function freeze(rows)
    local frozen={}
    for _,r in pairs(rows) do frozen[#frozen+1]=r end
    table.sort(frozen,function(a,b) return a.n<b.n end)
    return frozen
end
local function encode(r) return r.g.." "..r.n.." "..r.body end
local function parse(s)
    local g,n,body=s:match("^(%d+) (%d+) (.+)$")
    if positive(g) and positive(n) then return row(decimal(g),decimal(n),body) end
end
return {decimal=decimal,row=row,check=check,apply=apply,freeze=freeze,encode=encode,parse=parse}
