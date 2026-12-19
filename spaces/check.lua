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
