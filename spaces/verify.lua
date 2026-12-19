-- Start with no replica state after reopening the compacted journal.
local replica=dofile("spaces/replica.lua")
local s=replica.sync(path.."/cold",exchange)
assert(s.g==3 and s.n==17)
assert(not s.rows.gone and not s.rows.title and s.rows.replace.value=="final")
assert(s.rows.safe.value=="offline-safe" and s.rows.race.value=="won-by-A")
local count=0
for _,r in pairs(s.rows) do
    if r.n>=11 and r.n<=13 then count=count+1 end
end
assert(count==3)
assert(exchange("publish 3 v2 A17 Change replace 2-9 final")=="seen 17")
assert(exchange("publish 3 v2 stale Change gone 1-1 stale")=="deleted")
assert(exchange("publish 3 v2 stale Change title 2-10 stale")=="deleted")
assert(exchange("publish 3 v2 stale Delete replace 1-4")=="changed")
assert(exchange("next 3 17 * *")=="empty")
local before=assert(io.open(path.."/B","r"))
local after=assert(io.open(path.."/cold","r"))
assert(before:read("a")==after:read("a"))
before:close()
after:close()
print("PASS cold reopen, exact replica match, 3 guest facts, no resurrected records")
