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
    -- Read the tuple and its exact Station revision in a single snapshot.
    -- Never substitute the latest revision when sending a delayed completion.
    local function ticket_key(key)
        return key:match("^tuple%-%d+$") or key:match("^order%-%d+%-%d+$")
    end
    api["ticket-view"]=function(name)
        assert(name==M.mount,"select the Station Space")
        local p,view=M.load(),{}
        for key,row in pairs(p.rows) do
            if ticket_key(key) and (key:match("^tuple%-") or row.id=="sale" or row.id:match("^ticket%-")) then
                local op,worker=row.id:match("^ticket%-(%a+)%-%d+%-%w+%-(%w+)$")
                local shipment=p.rows["dispatch-"..key]
                local tracking
                if op=="finish" and shipment and shipment.id=="dispatch-"..row.n
                   and shipment.value==row.value then tracking=shipment.n end
                view[key]={space=p.id,key=key,revision=row.n,worker=worker or "none",tracking=tracking,
                           phase=op=="finish" and "done" or op and "held" or "ready",
                           value=row.value}
            end
        end
        return view
    end
    api["ticket-step"]=function(name,op,ticket,worker,data)
        assert(name==M.mount and (op=="take" or op=="move" or op=="finish" or op=="ship"))
        assert(ticket.space:match("^%x+$") and #ticket.space==32 and ticket_key(ticket.key))
        assert(math.type(ticket.revision)=="integer" and ticket.revision>0)
        for _,who in ipairs({ticket.worker,worker}) do
            assert(#who<=24 and who:match("^[a-z0-9]+$"),"use a lowercase worker name or number")
        end
        assert(#data<=240 and data:match("^[%w_-]+$"))
        local reply=query(table.concat({"ticket",ticket.space,op,ticket.revision,
                                         ticket.key,ticket.worker,worker,data}," "))
        local status,rev=reply:match("^(%a+) (%d+)$")
        if rev then return status,assert(math.tointeger(rev)) end
        return reply
    end
    -- One bounded datagram, one receipt per proposal in request order.
    api["ticket-batch"]=function(name,op,items)
        assert(name==M.mount and (op=="take" or op=="move" or op=="finish"))
        assert(#items>=1 and #items<=32)
        local id=items[1].job.space
        assert(#id==32 and id:match("^%x+$"))
        local rows,seen={},{}
        for i,item in ipairs(items) do
            local j=item.job
            local k=assert(j.key:match("^tuple%-([1-9]%d*)$"))
            assert(not seen[k] and j.space==id and math.type(j.revision)=="integer" and j.revision>0)
            seen[k]=true
            local fields={k,j.revision}
            local function add(w)
                assert(#w<=24 and w:match("^[a-z0-9]+$") and w~="none")
                fields[#fields+1]=w
            end
            if op~="take" then add(j.worker) end
            if op=="finish" then
                assert(#item.data<=240 and item.data:match("^[%w_-]+$"))
                fields[#fields+1]=item.data
            else add(item.worker) end
            rows[i]=table.concat(fields,",")
        end
        local text=table.concat({"batch",id,op,table.concat(rows,";")}," ")
        assert(#text<=1435,"reduce batch size to fit one UDP packet")
        local replies={}
        for row in query(text):gmatch("[^;]+") do
            local status,rev=row:match("^(%a+) (%d+)$")
            if status then
                assert(status=="stored" or status=="duplicate")
                replies[#replies+1]={status=status,revision=assert(math.tointeger(rev))}
            else
                assert(row=="stale" or row=="closed" or row=="conflict",row)
                replies[#replies+1]={status=row}
            end
        end
        assert(#replies==#items,"incomplete batch receipt")
        return replies
    end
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
