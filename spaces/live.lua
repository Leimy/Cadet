-- Two four-CPU boots share one hosted Space. A recovery epoch is local
-- to a boot. The Space generation survives the server restart.
local boot=dofile("spaces/bridge.lua")
local run=assert(path:match("^build/spaces/run%.(%w+)$"))
local log={}
io.stdout:setvbuf("line")
print("Space on 127.0.0.1:"..port,accel,path)
for _,name in ipairs{"A","B"} do
    local f=assert(io.open(path.."/"..name,"w"))
    assert(f:write("1 0\n"))
    assert(f:close())
end

local function position(name)
    local f=assert(io.open(path.."/"..name,"r"))
    local value=f:read("l")
    assert(f:close())
    return value
end

-- Each poll runs an independent executable. Only it can advance its cursor.
local function poll(name,first,last)
    local cmd=("./build/spaces/loopback observe %d %s/%s"):format(port,path,name)
    local reader=assert(io.popen(cmd))
    local got=reader:read("a")
    assert(reader:close())
    local expected={}
    for i=first,last do expected[#expected+1]=i.." "..log[i].."\n" end
    assert(got==table.concat(expected),name.." unexpected delivery: "..got)
    assert(position(name)=="1 "..last)
end

local pending
local function send(request)
    if #log==2 and not pending then
        -- The actual server is killed by its supervisor before replying.
        assert(position("A")=="1 2" and position("B")=="1 1")
        assert(exchange(request)==nil,"unexpected ACK before worker death")
        pending=request
        return nil
    elseif #log==2 then
        assert(request==pending,"retry changed the publication")
    end
    return exchange(request)
end

local function committed(n,status,id,body,data)
    assert(n==#log+1)
    if n==3 then
        assert(pending and status=="seen")
        print("Retry returned seen 3. A resumes from 2 and B still holds 1.")
        assert(exchange("publish 1 v1 "..id.." Stopped 2")=="conflict")
    else
        assert(status=="stored")
    end
    log[n]=body
    poll("A",n,n)
    if n==1 then
        poll("B",1,1)
        print(n,data,"A and B read 1. B goes offline.")
    elseif n<5 then
        if n==2 then
            -- A read response lost before checkpointing consumes nothing.
            assert(exchange("!next 1 1 * *")==nil)
        end
        assert(position("B")=="1 1")
        print(n,data,"A read "..n..(n==3 and " after restart" or ""))
    elseif n==5 then
        poll("B",2,5)
        poll("B",6,5) -- immediately reconnect again, no redelivery
        print(n,data,"A read 5. B resumed from 1 and read 2, 3, 4, 5.")
    else
        poll("B",6,6)
        print(n,data,"A and B read 6.")
    end
end


for trial=1,2 do
    boot(trial,"relief-"..run.."-"..trial,1,send,committed)
end
assert(exchange("next 1 0 Recovered 2")=="3 "..log[3])
assert(exchange("next 1 0 Recovered 3")=="6 "..log[6])
assert(exchange("next 1 6 * *")=="empty")
-- Verify the file itself, independently of the reconstructed in-memory view.
local file=assert(io.open(path.."/space.log","r"))
assert(file:read("l")=="CadetSpace1 run."..run)
for i,body in ipairs(log) do
    local record="publish 1 "..body
    assert(file:read("l")==("%08d %03d %s"):format(i,#record,record))
end
assert(file:read("l")==nil and file:close())
print("PASS 2 live four-CPU recoveries, 6 journal records, both readers caught up, 1 crash, 0 duplicates")
