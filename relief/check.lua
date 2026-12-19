-- The original 150 words are the guard guest's report. The extension
-- records the claim word, spending and each actor's proposal and receipt.
local check = dofile("relief/report.lua")
local run = dofile("policy/boot.lua")
local dir = "build/relief/"
local accel, runs = arg[1] or "tcg", tonumber(arg[2] or "3")
assert(accel=="hvf" or accel=="tcg")
assert(math.type(runs)=="integer" and runs>0)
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
