-- Replay actual four-CPU boot reports. Each call reconnects over TCP.
local function event(name)
    local w,i={},0
    for line in io.lines("build/relief/"..name.."-tcg.out") do
        w[i]=assert(tonumber(line,16)); i=i+1
    end
    assert(i==184 and w[156]==1 and w[161]>0)
    return ("Recovered %s %d %d"):format(name,w[112],w[161])
end
local a,b=event("first-a"),event("first-b")
local send="publish 1 "..a
assert(exchange("!"..send)==nil)
assert(exchange(send)=="seen 1")
assert(exchange("publish 1 "..b)=="stored 2")
assert(exchange("publish 1 Recovered first-a 3 1")=="conflict")
assert(exchange("publish 1 Recovered bogus 9 1")=="invalid")
local all="next 1 0 Recovered *"
assert(exchange(all)=="1 "..a and exchange(all)=="1 "..a)
assert(exchange("next 1 0 Recovered 3")=="2 "..b)
assert(exchange("next 1 1 Recovered *")=="2 "..b)
assert(exchange("next 1 2 Recovered *")=="empty")
print("TCP readers observed",a,b)
assert(exchange("reset 1 fixture")=="resync 2")
assert(exchange(send)=="resync 2" and exchange(all)=="resync 2")
assert(exchange("next 2 0 Recovered *")=="empty")
print("Passed reconnect, lost reply, deduplication, conflict, filtering, cursors and stale generation")
-- While a reader is offline, reaching capacity must preserve its backlog.
assert(exchange("publish 2 v1 bad Recovered 2 4 0")=="invalid")
assert(exchange("publish 2 v1 bad Installed 4")=="invalid")
-- Record 4 lands after the generation change. The worker dies before reply.
assert(exchange("publish 2 v1 e1 Stopped 2")==nil)
assert(exchange("publish 2 v1 e1 Stopped 2")=="seen 1")
assert(exchange(send)=="resync 2" and exchange(all)=="resync 2")
for i=2,8 do
    assert(exchange("publish 2 v1 e"..i.." Stopped 2")=="stored "..i)
end
assert(exchange("publish 2 v1 e9 Stopped 2")=="full")
assert(exchange("publish 2 v1 e1 Stopped 2")=="seen 1")
assert(exchange("next 2 0 * *")=="1 v1 e1 Stopped 2")
assert(exchange("next 1 6 * *")=="resync 2")
-- Even a cursor that is numerically valid in generation 2 needs a snapshot.
local file=assert(io.open(path.."/stale","w"))
assert(file:write("1 6\n") and file:close())
assert(path:match("^build/spaces/run%.%w+$"))
local reader=assert(io.popen(("./build/spaces/loopback observe %d %s/stale"):format(port,path)))
assert(reader:read("a")=="resync 2\n" and reader:close())
file=assert(io.open(path.."/stale","r"))
assert(file:read("a")=="1 6\n" and file:close())
print("Passed full log, retry at capacity and stale cursor with reused offsets")
