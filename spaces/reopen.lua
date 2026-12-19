-- Cold start from a completed live run, with no guest or bridge process.
local facts={}
for i=1,6 do
    local line=assert(exchange("next 1 "..(i-1).." * *"))
    local cursor,body=line:match("^(%d+) (v1 .+)$")
    assert(tonumber(cursor)==i,"missing live record "..i)
    facts[i]=body
end
assert(exchange("next 1 6 * *")=="empty")
assert(exchange("publish 1 "..facts[3])=="seen 3")
for _,name in ipairs{"A","B"} do
    local file=assert(io.open(path.."/"..name,"r"))
    local gen,cursor=file:read("n","n")
    assert(file:close() and gen==1 and cursor==6)
    assert(exchange(("next %d %d * *"):format(gen,cursor))=="empty")
end
print("PASS cold reopen, 6 events, retry seen 3, both checkpoints current")
