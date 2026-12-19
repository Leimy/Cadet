-- A full-state reader. The checkpoint and rows are replaced together.
-- Offline work lives in a separate, immutable branch file.
local R=dofile("spaces/records.lua")
local function save(name,write)
    local f=assert(io.open(name..".new","w"))
    write(f)
    assert(f:close())
    assert(os.rename(name..".new",name))
end
local function load(name)
    local f,err,code=io.open(name,"r")
    if not f then
        assert(code==2,err)
        return {g=1,n=0,rows={}}
    end
    local g,n=f:read("n","n")
    assert(g and n and f:read("l")=="")
    local state={g=g,n=n,rows={}}
    for line in f:lines() do
        local r=assert(R.parse(line))
        assert(r.n<=n and r.g<=g and not state.rows[r.key] and r.kind~="Delete")
        state.rows[r.key]=r
    end
    assert(f:close())
    return state
end

-- If another generation wins during transfer, discard the partial image.
-- No checkpoint advances until the whole new view is ready.
local function snapshot(g,send)
    local header=assert(send("snapshot "..g.." head"))
    local newer=header:match("^resync (%d+)$")
    if newer then return nil,newer end
    local epoch,cut,count=header:match("^base (%d+) (%d+) (%d+)$")
    assert(epoch==g)
    local fresh={g=tonumber(g),n=tonumber(cut),rows={}}
    local last=0
    for i=1,tonumber(count) do
        local line=assert(send("snapshot "..g.." "..i))
        newer=line:match("^resync (%d+)$")
        if newer then return nil,newer end
        local r=assert(R.parse(line))
        assert(last<r.n and r.n<=fresh.n and r.g<fresh.g and r.kind~="Delete")
        assert(not fresh.rows[r.key])
        fresh.rows[r.key],last=r,r.n
    end
    return fresh
end

local function sync(name,send)
    local state=load(name)
    while true do
        local line=assert(send(("next %d %d * *"):format(state.g,state.n)))
        if line=="empty" then break end
        local newer=line:match("^resync (%d+)$")
        if newer then
            repeat state,newer=snapshot(newer,send) until state
        else
            local n,body=line:match("^(%d+) (.+)$")
            assert(tonumber(n)==state.n+1,"gap in Space log")
            state.n=state.n+1
            R.apply(state.rows,assert(R.row(state.g,state.n,body)))
        end
    end
    save(name,function(f)
        assert(f:write(state.g," ",state.n,"\n"))
        for _,r in ipairs(R.freeze(state.rows)) do assert(f:write(R.encode(r),"\n")) end
    end)
    return state
end

local function fork(name,branch,edits)
    local state=load(name)
    local existing,err,code=io.open(branch,"r")
    if existing then existing:close(); error("branch exists") end
    assert(code==2,err)
    save(branch,function(f)
        for _,edit in ipairs(edits) do
            local key,value=edit[1],edit[2]
            local base=assert(state.rows[key],"offline edits require an existing record")
            assert(base.value and value:match("^[%w%-_]+$"))
            assert(f:write(key," ",base.version," ",base.value," ",value,"\n"))
        end
    end)
end

-- A Change is always conditional, including after a successful local check.
-- Never turn a missing target into a Create. Leave conflicts on the branch.
local function merge(name,branch,prefix,send)
    local state=load(name)
    local results={}
    local edits={}
    local i=0
    for line in io.lines(branch) do
        i=i+1
        local key,base,original,proposed=line:match("^(%S+) (%S+) (%S+) (%S+)$")
        assert(key and not results[key])
        edits[i]={key,base,original,proposed}
        local now=state.rows[key]
        local op=prefix.."-"..i
        local status
        if not now then status="deleted"
        elseif now.id==op and now.base==base and now.value==proposed then
            status="seen "..now.n
        elseif now.version~=base or now.value~=original then status="changed"
        else
            local msg=("publish %d v2 %s Change %s %s %s"):format(
                state.g,op,key,base,proposed)
            status=assert(send(msg) or send(msg))
        end
        results[key]=status
    end
    -- Include concurrent commits in the review, even those that arrived
    -- after our read but before the conditional write reached the server.
    local latest=sync(name,send)
    save(branch.."."..latest.g.."-"..latest.n..".tsv",function(f)
        assert(f:write("Record\tBase version\tOriginal\tProposed\tCurrent at ",
                       latest.n,"\tResult\n"))
        for _,edit in ipairs(edits) do
            local key=edit[1]
            local now=latest.rows[key]
            assert(f:write(table.concat(edit,"\t"),"\t",now and now.value or "(deleted)",
                           "\t",results[key],"\n"))
        end
    end)
    return results
end
return {load=load,sync=sync,fork=fork,merge=merge}
