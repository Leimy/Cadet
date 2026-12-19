-- One polling session in a fresh OS process. The caller supplies only a
-- checkpoint path. No observer state lives in the server or the bridge.
local file=assert(io.open(path,"r"))
local generation,cursor=file:read("n","n")
assert(file:close())
assert(math.type(generation)=="integer" and generation>0)
assert(math.type(cursor)=="integer" and cursor>=0)
while true do
    local reply=assert(exchange(("next %d %d * *"):format(generation,cursor)))
    if reply=="empty" then return end
    if reply:match("^resync %d+$") then
        print(reply)
        return  -- retain the old position until a snapshot can replace it
    end
    local n=tonumber(reply:match("^(%d+) "))
    assert(n==cursor+1,"discontinuous Space log: "..reply)
    -- Deliver first. A crash before rename can replay this record.
    assert(io.stdout:write(reply,"\n"))
    assert(io.stdout:flush())
    local tmp=assert(io.open(path..".new","w"))
    assert(tmp:write(generation," ",n,"\n"))
    assert(tmp:close())
    assert(os.rename(path..".new",path))
    cursor=n
end
