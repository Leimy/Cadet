-- Shared zero-based flight report checks for the four-CPU guests.
local function notice(s) return (s >> 24) & 0xffff end
local function state(v,low) return v << 40 | low end
local function verify(w, mode)
    local hz, order, retries, drains = w[0], w[2], w[3], w[4]
    assert(hz > 0 and w[1] == 0 and (drains == 1 or drains == 2))
    assert(order == (drains == 1 and 0x1141 or 0x11141))
    local slices = drains+3
    assert(w[56] == state(5+2*slices, slices << 8))
    local build, other, finish = 0, 0, 0
    for i=1,slices do
        local a,b = w[86+2*i],w[87+2*i]
        assert(a >= finish and b > a)
        if i == slices-1 then other = b-a else build = build+b-a end
        finish = b
    end
    assert(w[6] == other and w[7] == w[86+2*slices] and finish == w[20])
    local n = 1 << 24
    assert(w[17] == 18+n*(n+1)//2 and w[19] > 0 and w[22] == 0)
    for cpu=1,3 do
        local b = 8+16*(cpu-1)
        local cost = cpu == 1 and build or 0
        assert(w[b] == 1 and w[b+1] == hz//4-cost and w[b+2] == 0)
        assert(w[b+3] == cost and w[b+4] == 1 and w[b+5] == cpu)
        assert(w[b+6] == cost and w[b+7] == 0 and w[b+8] == 3)
        assert(w[b+10] > 0 and w[b+12] >= w[b+10] and w[b+15] == cpu)
        if cpu > 1 then
            assert(w[b+9] == 0 and w[b+11] == 0 and w[b+14] == 1)
            local d = 72+8*(cpu-2)
            local old, new = w[d],w[d+1]
            local bit = 1 << (cpu-1)
            local bell = old & 32 == 0 and 0 or (old >> 8 & 0xffff)
            assert(old & bit ~= 0 and new == ((old & ~bit)+(1<<40) | bell << 24))
            assert(w[d+4] >= w[60] and w[d+5] >= w[d+4] and w[b+12] >= w[d+5])
        end
    end
    assert(retries == 0 or retries == 1)
    if retries == 1 then
        assert(w[63] == 8 and w[64] == state(9,0x209) and w[65] == 1)
    end
    local first = state(6,0x22f)
    assert(w[72] == first or w[80] == first)
    assert(notice(w[66]) == 2 and w[66] & 32 ~= 0)
    if drains == 2 then assert(w[67] == state(10,0x3000329)) else assert(w[67] == 0) end
    local sends = w[75]+w[83]
    if mode < 5 then
        assert(sends == drains)
        if mode == 1 then
            assert(w[61] == first and w[62] == first and w[74]+w[82] >= 1)
            assert(w[66] == state(8,0x2000229) and drains == 1)
        elseif mode == 2 then assert(retries == 1 and drains == 1 and w[80] == state(8,0x20d))
        elseif mode == 3 then assert(drains == 2) end
        return
    end

    local physical, empty = w[104],w[105]
    assert(w[72] == first and w[106] == w[91] and retries == 0)
    assert(physical == drains+empty and physical <= sends and sends <= 2)
    if empty > 0 then assert(notice(w[107]) == 0) end
    if mode == 9 then
        assert(drains == 2 and w[75] == 0 and w[83] == 2)
        assert(w[110] == w[73] and w[66] == w[73] and notice(w[100]) ~= 2)
        assert(w[80] == state(9,0x32d) and w[101] == w[67])
        return
    end
    assert(w[80] == w[73] and w[66] == w[81] and drains == 1)
    assert(w[75] == (notice(w[100]) == 2 and 1 or 0))
    assert(w[83] == (notice(w[101]) == 2 and 1 or 0))
    if mode == 5 then assert(w[75] == 0 and w[83] == 1)
    elseif mode == 6 or mode == 7 then
        assert(sends == 2 and w[100] == w[73] and w[101] == w[81])
        if mode == 7 then
            assert(empty == 1 and w[107] == state(12,0x429))
            assert(w[108] & 7 == 1 and w[109] >= w[94] and w[109] <= w[95])
            assert(w[111] == w[103] and w[111] > w[109])
        end
    end
end

return verify
