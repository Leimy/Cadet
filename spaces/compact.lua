-- Schedule publications between actual requests, without wall-clock sleeps.
local replica=dofile("spaces/replica.lua")
local boot=dofile("spaces/bridge.lua")
local b,branch=path.."/B",path.."/B.fork"
local run=assert(path:match("^build/spaces/run%.(%w+)$"))
local function expect(request,want)
    local got=exchange(request)
    assert(got==want,request.." expected "..tostring(want).." got "..tostring(got))
    return got
end
local function read(file)
    local f=assert(io.open(file,"r"))
    local s=f:read("a")
    assert(f:close())
    return s
end
local function write(g,n,op)
    expect(("publish %d v2 A%d %s"):format(g,n,op),"stored "..n)
end
io.stdout:setvbuf("line")
print("Compaction",accel,path)
local keys={"gone","title","safe","replace","race"}
local edits={}
for i,key in ipairs(keys) do
    write(1,i,"Create "..key.." 1 initial-"..key)
    edits[i]={key,"offline-"..key}
end
assert(replica.sync(b,exchange).n==5)
-- Race the conditional write before processing the uncontested edit.
edits[3],edits[5]=edits[5],edits[3]
replica.fork(b,branch,edits)
local offline,original=read(branch),read(b)
print("B left at 5 with five local edits.")
write(1,6,"Delete gone 1-1")
write(1,7,"Change title 1-2 online-title")
write(1,8,"Delete replace 1-4")
expect("compact 1 begin","base 2 8 3")
expect("compact 2 step","copied 1")
-- Crash with a partial candidate and a newer committed event in the old log.
local ninth="publish 2 v2 A9 Create replace 2 new-incarnation"
expect(ninth,nil)
expect(ninth,"seen 9")
expect("publish 1 v2 A1 Create gone 1 initial-gone","resync 2")
expect("publish 2 v2 A1 Create gone 1 initial-gone","invalid")
expect("publish 2 v2 B0 Change gone 1-1 stale","deleted")
expect("publish 2 v2 B0 Change replace 1-4 stale","changed")
expect("next 2 5 * *","resync 2")
print("Recovered cut 8 and write 9. Stale replay, edit and name reuse rejected.")

-- Losing the transfer midway must leave B's prior checkpoint untouched.
local ok,err=pcall(replica.sync,b,function(req)
    if req=="snapshot 2 2" then error("interrupted download") end
    return exchange(req)
end)
assert(not ok and err:match("interrupted download") and read(b)==original)

local seen={}
local state=replica.sync(b,function(req)
    local line=assert(exchange(req))
    if req=="snapshot 2 1" then
        -- Modify a row B has not downloaded yet. The frozen row must retain
        -- its old version. Run a real four-CPU guest during incremental copy.
        write(2,10,"Change title 1-7 newer-title")
        boot(1,"relief-"..run.."-1",2,exchange,function(n,status)
            assert(status=="stored" and n>=11 and n<=13)
            expect("compact 2 step","copied "..(n-10))
        end)
    elseif req=="snapshot 2 2" then
        expect("compact 2 step","installed 13")
        expect(ninth,"seen 9")
    elseif req=="snapshot 2 3" then
        assert(line=="1 7 v2 A7 Change title 1-2 online-title")
    elseif req:match("^next 2 ") and line~="empty" then
        seen[#seen+1]=assert(line:match("^(%d+) "))
    end
    return line
end)
assert(table.concat(seen,",")=="9,10,11,12,13")
assert(state.n==13 and state.rows.title.value=="newer-title" and not state.rows.gone)
assert(state.rows.replace.value=="new-incarnation")
assert(not read(path.."/space.log"):find("initial-gone",1,true))
print("B installed snapshot 8 and applied 9, 10, 11, 12, 13 in order.")

local results=replica.merge(b,branch,"B",function(req)
    if req:find(" Change race ",1,true) then
        -- A commits between B's comparison and its conditional write.
        write(2,14,"Change race 1-5 won-by-A")
    end
    return exchange(req)
end)
assert(results.gone=="deleted" and results.replace=="changed" and results.title=="changed")
assert(results.race=="changed" and results.safe=="stored 15")
assert(read(branch)==offline)
local review=read(branch..".2-15.tsv")
assert(review:find("offline-race\twon-by-A\tchanged",1,true))
assert(review:find("offline-gone\t(deleted)\tdeleted",1,true))
print("Merge: safe stored at 15. gone deleted. title, replace and race conflicted.")
write(2,16,"Delete title 2-10")
state=replica.sync(b,exchange)
assert(state.n==16 and state.rows.safe.value=="offline-safe" and not state.rows.title)
assert(state.rows.race.value=="won-by-A")
-- Another cut overtakes a slow download. Partial generation 2 must be
-- discarded, including the title that no longer exists in generation 3.
local restarted=false
local fresh=replica.sync(path.."/slow",function(req)
    local line=exchange(req)
    if req=="snapshot 2 1" then
        expect("compact 2 begin","base 3 16 6")
        write(3,17,"Change replace 2-9 final")
    elseif req=="snapshot 2 2" then
        assert(line=="resync 3")
        restarted=true
    end
    return line
end)
assert(restarted and fresh.n==17 and not fresh.rows.title and not fresh.rows.gone)
for i=1,6 do expect("compact 3 step","copied "..i) end
expect("compact 3 step","installed 17")
assert(replica.sync(b,exchange).n==17 and read(b)==read(path.."/slow"))
-- Retrying the original branch after another compaction cannot mutate a
-- new incarnation or re-apply an edit that already made it into the image.
local retry=replica.merge(b,branch,"B",function(request)
    assert(not request:match("^publish "),request)
    return exchange(request)
end)
assert(retry.gone=="deleted" and retry.title=="deleted" and retry.safe=="seen 15")
assert(retry.replace=="changed" and retry.race=="changed")
assert(read(branch)==offline)
print("PASS second cut interrupted transfer. Both replicas agree at 17, branch intact.")
