-- Run from keel-spark after coalesce/build.sh. All offsets are zero based.
local accel, runs = arg[1] or "tcg", tonumber(arg[2] or "6")
assert(accel == "hvf" or accel == "tcg")
assert(math.type(runs) == "integer" and runs > 0)
local dir = "build/coalesce/"
local modes = {"merge","during","after","open","help","race","late","wake","solo"}
local function read(name)
    local f = assert(io.open(dir .. name, "rb"))
    local data = f:read("a")
    f:close()
    return data
end
local function image(name, mode)
    local data = read(name .. ".img")
    -- mov x0, #MODE at the start of the user page
    assert(string.unpack("<I4",data,12289) == 0xd2800000 | mode << 5)
    return data:sub(1,12288) .. data:sub(12293)
end
local common = image("merge",1)
local function guest(name, mode, trace)
    local cpu = accel == "hvf" and "host" or "cortex-a53"
    local log = dir .. name .. ".log"
    local cmd = "timeout 8 qemu-system-aarch64 -machine virt,gic-version=3 -smp 4" ..
        " -m 1G -nodefaults -display none -nic none -no-reboot -serial stdio" ..
        " -cpu " .. cpu .. " -accel " .. accel .. " -kernel " .. dir .. name .. ".img" ..
        (trace and " -d int -D " .. log or "")
    local f = assert(io.popen(cmd))
    local data = f:read("a")
    local ok, _, code = f:close()
    local out = assert(io.open(dir .. name .. "-" .. accel .. ".out","w"))
    out:write(data)
    out:close()
    assert(ok, name .. " guest failed, exit " .. code)
    local w, n = {}, 0
    for line in data:gmatch("[^\r\n]+") do
        assert(#line == 16 and line:match("^%x+$"), line)
        w[n], n = tonumber(line,16), n+1
    end
    assert(n == (mode < 5 and 100 or 112) and w[57] == mode, name .. " report")
    if trace then
        local entry = {}
        for pc,symbol in read(name .. ".dis"):gmatch("(%x+) <(%w+)>:") do
            entry[symbol] = tonumber(pc,16)
        end
        local counts, irqs = {}, 0
        for line in io.lines(log) do
            if line:find("[IRQ]",1,true) then
                assert(line:find("on CPU 0",1,true))
                irqs = irqs+1
            end
            local pc = tonumber(line:match("Exception return .* to AArch64 EL0 PC 0x(%x+)$") or "",16)
            if pc then counts[pc] = (counts[pc] or 0)+1 end
        end
        assert(irqs == (w[104] or w[4]))
        assert(counts[entry.client] == 3 and counts[entry.spare] == 3)
        assert(counts[entry.scheduler] == 1 and counts[entry.compiler] == 1)
        assert(counts[entry.other] == 1 and counts[entry.dispatch+8] == 3+w[4]+w[3])
    end
    return w
end

local verify = dofile("coalesce/report.lua")

for mode,name in ipairs(modes) do
    assert(image(name,mode) == common)
    local totals = {}
    for i=1,runs+(accel == "tcg" and 1 or 0) do
        local trace = i > runs
        local w = guest(name,mode,trace)
        verify(w,mode)
        local record = ("%d+%d writes, %d IRQ, %d drains"):format(w[75],w[83],w[104] or w[4],w[4])
        if trace then print(name,"trace",record)
        else totals[record] = (totals[record] or 0)+1 end
    end
    for record,count in pairs(totals) do print(name,count,record) end
    io.stdout:flush()
end
print(accel,"passed",runs*#modes,"boots",accel=="tcg" and #modes or 0,"traces")
