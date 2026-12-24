-- Owner-only mount. Forks use the ordinary Cadet journal, including
-- tombstones. The origin pins both the Station identity and a fork ID.
local api,request,R,value,exists,newID,caller=...
local M={name="shared"}
local suffix=0
while exists(M.name) do
    suffix=suffix+1
    M.name="shared-"..suffix
end
local function query(text)
    assert(os.getenv("CADET_SHARED") and caller()=="user",
           "reopen this collection with --live --station HOST to reach the parent")
    local tag="CS1 "..newID():sub(5).." "
    local response=request(7002,tag..text)
    if type(response)=="table" then
        if response.actor then
            error("Station UDP "..response.actor.." "..response.status..". Fund the network actors and retry.")
        end
        error("Station UDP pending. Collect with (c.udp) or reopen the desk, then retry.")
    end
    assert(response and response:sub(1,#tag)==tag,"wrong Station reply")
    local line=response:sub(#tag+1)
    assert(line~="offline","guest database unavailable. Check the Station volume and retry.")
    assert(line~="invalid","invalid Station request")
    return line
end

function M.load(expected)
    for attempt=1,4 do
        local p={g=1,n=0,rows={},removed={},removedReads={}}
        local last=0
        repeat
            local page=query("read "..p.n.." "..last)
            if page=="retry" then break end
            local lines=page:gmatch("[^;]+")
            local id,n=lines():match("^(%x+) (%d+)$")
            assert(id and (not expected or expected==id),"different Station Space")
            assert(last==0 or (id==p.id and tonumber(n)==p.n),"inconsistent snapshot")
            p.id,p.n=id,tonumber(n)
            local start=last
            for row in lines do
                local rev,key,op,v=row:match("^(%d+) ([%w-]+) ([%w-]+) (%S+)$")
                rev=assert(tonumber(rev))
                assert(rev>last and rev<=p.n)
                last=rev
                if v=="!" then p.removed[key]=rev
                else
                    p.rows[key]=assert(R.row(1,rev,"v2 "..op.." Create "..key.." 1 "..v.."|"))
                end
            end
            if last==p.n then return p end
            assert(last>start,"incomplete Station snapshot")
        until false
    end
    error("Station changed while reading. Retry the snapshot.")
end

function M.origin(p)
    return "station/"..p.id.."/"..newID()
end

function M.commit(p,base,key,r)
    local inherited=base.rows[key]
    local v=r.fork==nil and "!" or tostring(r.fork)
    return query(table.concat({"commit",p.id,p.n,base.n,key,
                  inherited and inherited.version or "0-0",r.id,v}," "))
end

if os.getenv("CADET_SHARED") then
    M.mount=M.name
    local spaces=api.spaces
    function api.spaces()
        local list=spaces()
        list[#list+1]=M.name
        table.sort(list)
        return list
    end
    for _,method in ipairs({"show","get","info","where","snapshot"}) do
        local previous=api[method]
        api[method]=function(name,...)
            if name~=M.name then return previous(name,...) end
            local p=M.load()
            if method=="get" then return value(p.rows[(...)]) end
            local info={name=name,source="station",id=p.id,cursor=p.n,access="fork"}
            if method=="info" or method=="where" then return info end
            local data={}
            for key,row in pairs(p.rows) do data[key]=value(row) end
            if method=="show" then return data end
            info.rows=data
            return info
        end
    end
end
return M
