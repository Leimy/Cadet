-- One owner console, one serialized link. The guest commits each durable
-- transition before space.lua applies it to the session's in-memory view.
local request,newID=...
local M={}
local LIST,READ,ORIGIN,CREATE,APPEND,CHECKPOINT,OBJECT=1,2,3,4,5,6,7
local chunk=3968
local function call(op,name,seen,pos,total,bytes)
    local packet=string.pack("<I8I8I8I8c48",op,seen,pos,total,name)..(bytes or "")
    local reply=request("volume "..#packet.."\n",packet)
    local status,rev,n=string.unpack("<I8I8I8",reply)
    assert(n==#reply-24 and n<=chunk,"invalid guest Space reply")
    assert(status==0,({"unknown guest Space or object: "..name,"Space already exists or revision changed: "..name,
                       "invalid guest Space request","guest Space storage failed or full"})[status])
    return rev,reply:sub(25)
end

local bootErrors={[2]="plan changed after selection",[5]="unknown actor",
    [6]="missing drawing surface",[7]="surface in use",[8]="invalid input",
    [9]="unsupported architecture",[10]="source changed",[11]="missing executable",
    [12]="invalid program, binding or system role",[13]="invalid ELF"}
function M.boot(name)
    local code,data=call(not name and 14 or name=="desktop-boot" and 16 or 15,name or "-",0,0,0)
    local active,pending,rejected=string.unpack("<c48c48c48",data)
    local function text(value) return value:match("^[^%z]+") end
    return {active=text(active),pending=text(pending),rejected=text(rejected),
            reason=code~=0 and code or nil,detail=bootErrors[code]}
end

local function get(op,name)
    local parts,rev,pos={},0,0
    repeat
        local nextRev,data=call(op,name,rev,pos,0)
        assert((pos==0 or nextRev==rev) and pos+#data<=65536,"inconsistent Space snapshot")
        parts[#parts+1]=data
        rev,pos=nextRev,pos+#data
    until #data<chunk
    return table.concat(parts),rev
end
local function put(op,name,rev,data)
    assert(#data>0 and #data<=65536,"expected 1..65536 bytes")
    local nextRev
    for pos=0,#data-1,chunk do
        nextRev=call(op,name,rev,pos,#data,data:sub(pos+1,pos+chunk))
    end
    assert(nextRev==rev+1,"missing guest commit")
    return nextRev
end

-- Only the owner may add names. No directory changes enter via UDP.
local directory={}
for name in get(LIST,"-"):gmatch("[^\n]+") do directory[name]=true end
function M.list()
    local names={}
    for name in pairs(directory) do names[#names+1]=name end
    return names
end
function M.save(bytes,text)
    local id=(text and "txt-" or "elf-")..newID():sub(-6)
    put(OBJECT,"."..id,0,bytes)
    return id
end
function M.object(id)
    local data=get(READ,"."..id)
    return data
end
local function header(name) return "CadetSpace1 "..name.."\n" end
local function frame(n,s)
    assert(#s>0 and #s<=512 and not s:find("[%z\n]"),"invalid journal record")
    return ("%08d %03d %s\n"):format(n,#s,s)
end
function M.create(_,name,parent,seed)
    assert(not directory[name],"Space exists: "..name)
    local log={header(name)}
    for i,s in ipairs(seed or {}) do log[#log+1]=frame(i,s) end
    local journal=table.concat(log)
    local base=parent and parent.."\n"..table.concat(seed,"\n").."\n" or ""
    put(CREATE,name,0,string.pack("<s8",journal)..base)
    directory[name]=true
end
function M.attach(send,name,store)
    local log,rev=get(READ,name)
    local first=header(name)
    assert(log:sub(1,#first)==first and log:sub(-1)=="\n","invalid guest journal")
    local n=0
    for row in log:sub(#first+1):gmatch("([^\n]*)\n") do
        n=n+1
        local s=row:sub(14)
        assert(row.."\n"==frame(n,s) and send(s,true)==true,"invalid guest record")
    end
    assert(send(nil,true),"incomplete guest snapshot")
    local staged={}
    function store.persist(line)
        rev=put(APPEND,name,rev,frame(n+1,line))
        n=n+1
    end
    function store.stage(line)
        staged[#staged+1]=frame(#staged+1,line)
    end
    function store.install()
        rev=put(CHECKPOINT,name,rev,first..table.concat(staged))
        n,staged=#staged,{}
    end
    local origin,cut=get(ORIGIN,name)
    assert(cut==rev,"origin changed during replay")
    if origin~="" then
        assert(origin:sub(-1)=="\n","invalid guest origin")
        return origin:gmatch("([^\n]*)\n")
    end
end
return M
