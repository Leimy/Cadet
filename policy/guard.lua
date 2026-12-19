-- Run from keel-spark. Offsets follow the existing policy guest through
-- word 133. The final 16 words are the two supervisor ledgers in guard.S.
local verify = dofile("coalesce/report.lua")
local run = dofile("policy/boot.lua")
local accel,runs = arg[1] or "tcg",tonumber(arg[2] or "3")
assert(accel == "hvf" or accel == "tcg")
assert(math.type(runs) == "integer" and runs > 0)
local dir = "build/policy/guard/"
local names = {"healthy","spin","poll","cascade","both","late"}
local sextant=dofile(dir.."sextant.lua")
for _,ms in ipairs{0,-1,1.5,1001} do assert(not pcall(sextant.actor,"s",ms)) end
assert(not pcall(sextant.actor,"not an entry",5))
local actor=sextant.actor("s",5)
assert(not pcall(sextant.supervise,actor,actor))
local before, after = (9<<40)|0x209, (11<<40)|0x309

local function stopped(w)
    -- The second timeout cannot pretend the in-flight build replied.
    assert(w[145] == before and w[56] == before and w[2] == 0x11)
    assert(w[1] == 1 and w[3] == 1 and w[4] == 1 and w[6] == 0)
    assert(w[9] == 0 and w[10] == w[0]//4 and w[11] == 0 and w[12] == 0)
    assert(w[14] == w[89]-w[88]+w[91]-w[90] and w[20] == 0)
    for _,b in ipairs{24,40} do
        assert(w[b+1] == w[0]//4 and w[b+2] == 0 and w[b+3] == 0)
        assert(w[b+4] == 1 and w[b+14] == 1)
    end
end

local function check(name,mode)
    local w,n=run(dir,accel,name)
    assert(n == 150 and w[57] == 2)
    local grant,primary,backup,reserve=w[134],w[135],w[136],w[142]
    assert(grant == w[0]*5//1000 and reserve == w[0]*3//1000 and w[137] > 0)
    assert(w[122] == w[0]//4 and w[122] == w[123]+w[127])
    assert(w[124] == 1+w[132] and w[131] == 0)
    if name == "cascade" then
        assert(w[125] == 1 and w[126] == 1 and w[133] >= w[0]//500)
    else
        assert(w[125] == 0 and w[126] == 0 and w[127] == w[128])
    end
    for i=0,1 do
        local limit=i == 0 and grant or reserve
        local used=limit-w[135+i]
        -- Every entry costs at least one tick. Late IRQ time can exceed
        -- the grant and must never spill into another account.
        assert(used >= w[137+i] and used <= limit)
        assert(used <= w[146+i]+w[137+i])
        if used < limit then assert(used >= w[146+i]) end
    end
    if name == "both" then
        stopped(w)
    else
        verify(w,2)
        assert(w[112] == mode and w[113] == w[139])
    end
    if name == "healthy" then
        assert(primary > 0 and backup == reserve and w[138] == 0 and w[139] == 0)
        assert(w[140] == 0 and w[149] == 5 and w[132] == 5)
    else
        local late = name == "late"
        assert(primary == 0 and w[141] > w[91])
        assert(w[143] == (late and after or before) and w[149] == 7)
        assert(w[132] == ((late or name == "cascade") and 3 or 2))
        if name == "both" then
            assert(w[139] == 2 and w[140] == 2 and backup == 0 and w[138] == 1)
        else
            assert(w[139] == 1 and w[145] == 0 and backup > 0 and backup < reserve)
            assert(w[114] == (late and 11 or 9) and w[115] == 9)
            assert(w[116] == w[144] and w[144] == (late and w[6] or 0))
            assert(w[117] == (late and 1 or 2))
            if name == "poll" then
                assert(w[140] <= 1)
            else
                assert(w[140] == 1)
            end
        end
    end
    local us=1e6/w[0]
    return {w[137],w[138],w[140],(grant-primary)*us,(reserve-backup)*us,w[133]*us,w[146]*us}
end

local csv=assert(io.open(dir..accel..".csv","w"))
csv:write("case,round,primary_entries,backup_entries,timer_irqs,primary_us,backup_us,policy_live_us,primary_raw_us\n")
for mode,name in ipairs(names) do
    local irqs,lo,hi=0,math.huge,0
    for i=1,runs do
        local row=check(name,mode-1)
        csv:write(name,",",i,",",table.concat(row,","),"\n")
        csv:flush()
        irqs,lo,hi=irqs+row[3],math.min(lo,row[1]),math.max(hi,row[1])
    end
    print(name,runs.." passed",irqs.." supervisor IRQs",lo..".."..hi.." primary entries")
    io.stdout:flush()
end
csv:close()
