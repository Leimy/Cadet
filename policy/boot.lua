-- Read the guest's zero-based, 64-bit UART report.
return function(dir, accel, name)
    local cpu = accel == "hvf" and "host" or "cortex-a53"
    local cmd = "timeout 8 qemu-system-aarch64 -machine virt,gic-version=3 -smp 4" ..
        " -m 1G -nodefaults -display none -nic none -no-reboot -serial stdio" ..
        " -cpu " .. cpu .. " -accel " .. accel .. " -kernel " .. dir .. name .. ".img"
    local f = assert(io.popen(cmd))
    local data = f:read("a")
    local ok, _, code = f:close()
    local out = assert(io.open(dir..name.."-"..accel..".out","w"))
    out:write(data)
    out:close()
    assert(ok,name .. " guest failed, exit " .. code)
    local w,n = {},0
    for line in data:gmatch("[^\r\n]+") do
        assert(#line == 16 and line:match("^%x+$"),line)
        w[n],n = tonumber(line,16),n+1
    end
    return w,n
end
