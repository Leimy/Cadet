-- Single in-memory authority. The Space generation and a local kernel
-- recovery epoch have independent meanings. No wire operation grants rights.
local generation, events, ids = 1, {}, {}
local function current() return "resync "..generation end
local function decimal(s)
    local n=tonumber(s)
    if math.type(n)=="integer" and n>=0 and tostring(n)==s then return n end
end
return function(request)
    local verb,g,body=request:match("^(%a+) (%d+) (.*)$")
    if not verb then return "invalid" end
    if decimal(g)~=generation then return current() end
    if verb=="publish" then
        local id,owner,ticks=body:match("^Recovered ([%w-]+) ([23]) (%d+)$")
        if not id or not decimal(ticks) or ticks=="0" then return "invalid" end
        local cursor=ids[id]
        if cursor then
            if events[cursor].body~=body then return "conflict" end
            return "seen "..cursor
        end
        if #events==8 then return "full" end
        events[#events+1]={owner=owner,body=body}
        ids[id]=#events
        return "stored "..#events
    elseif verb=="next" then
        local cursor,owner=body:match("^(%d+) Recovered ([23*])$")
        cursor=decimal(cursor)
        if not cursor or cursor>#events then return "invalid" end
        for i=cursor+1,#events do
            local e=events[i]
            if owner=="*" or owner==e.owner then return i.." "..e.body end
        end
        return "empty"
    elseif verb=="reset" and body=="fixture" then
        -- Explicit test boundary for discarding all records and dedup IDs.
        generation,events,ids=generation+1,{},{}
        return current()
    end
    return "invalid"
end
