-- The original 150 words are the guard guest's report. The extension
-- records the claim word, spending and each actor's proposal and receipt.
local run = dofile("policy/boot.lua")
local verify = dofile("coalesce/report.lua")
local dir = "build/relief/"
local accel, runs = arg[1] or "tcg", tonumber(arg[2] or "3")
assert(accel=="hvf" or accel=="tcg")
assert(math.type(runs)=="integer" and runs>0)
local packed = {[2]=0x302040002, [3]=0x304000203}
local function check(w,trial)
    verify(w,2)
    local id = w[112]
    local owed = (9<<40) | 0x209
    assert(w[57]==2 and w[113]==2 and w[114]==9 and w[115]==9)
    assert(w[135]==0 and w[136]==0 and w[139]==2 and w[140]==2)
    assert(w[143]==owed and w[145]==owed and w[149]==8)
    assert(w[180]==0x40230 and w[158]==(trial==3 and 0x200040220 or 0x200040230))
    assert(w[163]==trial and (id==2 or id==3))
    assert(trial==0 or id==(trial==1 and 2 or 3))
    assert(w[150]==packed[id] and w[156]==1 and w[153]==6)
    assert(w[155]>=w[141] and w[157]>=w[155] and w[154]>w[157])
    local grant = {[2]=w[0]*2//1000, [3]=w[0]*4//1000}
    local spent = w[161]
    assert(w[151]==0 and w[152]==grant[id] and spent>0 and spent<grant[id])
    assert(w[162]<=spent and spent<=w[162]+w[153])
    assert(w[159]+w[160]+spent==grant[2]+grant[3])
    for cpu=2,3 do
        local b=164+8*(cpu-2)
        local won=id==cpu
        assert(w[157+cpu]==grant[cpu]-(won and spent or 0))
        assert(w[b+3]==(won and 4 or 5) and w[b+4]==(won and 1 or 0))
        assert(w[b+5]==4 and w[b+6]==cpu)
        assert(w[b+7]==(won and w[154] or 0))
        if trial==3 and cpu==2 then
            assert(w[b]==0 and w[b+1]==0 and w[b+2]==0)
        else
            assert(w[b]==w[158] and w[b+1]==packed[cpu])
            assert(w[b+2]==(won and 0 or packed[id]))
        end
    end
    return id
end
local f=assert(io.open(dir..accel..".csv","w"))
f:write("case,round,winner,frequency,grant,spent,return_a,return_b,publish_to_install_ticks\n")
for k,name in ipairs{"race","first-a","first-b","revoke-a"} do
    local a=0
    for round=1,runs do
        local w,n=run(dir,accel,name)
        assert(n==184)
        local winner=check(w,k-1)
        if winner==2 then a=a+1 end
        f:write(table.concat({name,round,winner,w[0],w[152],w[161],w[159],w[160],w[157]-w[155]},","),"\n")
        f:flush()
    end
    print(name,runs.." passed",a.." A wins",(runs-a).." B wins")
    io.stdout:flush()
end
f:close()
