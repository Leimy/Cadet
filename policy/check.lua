-- Run from keel-spark. Rotate scenarios so the language order varies by boot.
local verify = dofile("coalesce/report.lua")
local accel, runs = arg[1] or "tcg", tonumber(arg[2] or "3")
assert(accel == "hvf" or accel == "tcg")
assert(math.type(runs) == "integer" and runs > 0)
local run = dofile("policy/boot.lua")
local dir = "build/policy/"
local modes = {"c","lua","fennel","c-hang","lua-hang","fennel-hang"}
local results = {}
local function boot(name,mode)
    local w,n = run(dir,accel,name)
    assert(n == 134 and w[119] == mode and w[57] == 2)
    verify(w,2) -- stale choice rejected, correct result, wakeups and exact client charges
    local stuck = mode >= 3
    local hz, reserve, left, debit, elapsed = w[0],w[122],w[123],w[127],w[128]
    assert(w[112] > 0 and w[113] > 0 and w[114] == 8192 and w[120] > 0)
    assert(w[118] == 0x4400 and w[116] <= 65536 and w[121] == w[116])
    assert((w[116] == 0) == (mode%3 == 0))
    assert(reserve == hz//4 and left > 0 and debit+left == reserve)
    assert(w[130] == hz//500 and w[131] == 0)
    assert(w[124] == 2+1024+64+w[132] and w[133] <= debit)
    if stuck then
        assert(w[117] == 1 and w[125] == 1 and w[126] == 1 and w[132] == 3)
        assert(w[133] >= w[130] and elapsed >= debit)
    else
        assert(w[117] == 0 and w[125] == 0 and w[126] == 0 and w[132] == 5)
        assert(elapsed == debit)
    end
    local ns = 1e9/hz
    return {w[112]*ns/w[114], w[120]*ns/w[114], w[113]*ns/1024,
            w[115]*ns/1000, w[116], (elapsed-debit)*ns/1000, w[133]*ns/1000}
end
local csv = assert(io.open(arg[3] or dir..accel..".csv","w"))
csv:write("mode,round,direct_ns,local_ns,ipc_ns,init_us,arena_bytes,overrun_us,live_debit_us\n")
for r=1,runs do
    for j=0,#modes-1 do
        local m = (j+r-1)%#modes
        local name = modes[m+1]
        local row = boot(name,m)
        csv:write(name,",",r,",",table.concat(row,","),"\n")
        csv:flush()
        results[name] = results[name] or {}
        for col,val in ipairs(row) do
            local t = results[name][col] or {}
            t[#t+1] = val
            results[name][col] = t
        end
    end
end
csv:close()
local function median(t)
    table.sort(t)
    return (t[(#t+1)//2]+t[(#t+2)//2])/2
end
print(accel, runs*#modes, "boots passed, boot medians")
print("mode          direct_ns  local_ns   IPC_ns   init_us   arena_B   overrun_us   live_debit_us")
for _,name in ipairs(modes) do
    local row = {}
    for k,t in ipairs(results[name]) do row[k] = median(t) end
    print(("%-12s %9.2f %9.2f %9.2f %9.2f %9d %11.3f %13.3f"):format(name,table.unpack(row)))
end
