-- One serialized authority. Cursors keep increasing across compactions.
local R=dofile("spaces/records.lua")
local inputs=dofile("spaces/inputs.lua")
local storage=... or _G
local generation,cut,events,ids,rows=1,0,{},{},{}
local frozen,copying,loading={},nil,nil
-- Named Spaces need to distinguish "never created" from "created and
-- deleted since the fork". Keep only the most recent deletion cursor.
local removed,removedReads,markers={},{},{}
local function current() return "resync "..generation end
local function head() return cut+#events end
if storage.named then
    function storage.inspect()
        return {g=generation,n=head(),rows=rows,removed=removed,removedReads=removedReads,
                copying=copying,room=8-#events,cut=cut,frozen=frozen,events=events}
    end
end
local function manifest()
    return ("base %d %d %d"):format(generation,cut,#frozen)
end

-- Recovery of the immutable prefix. Only the journal reader can invoke this.
local function restore(line)
    if not loading then
        local g,c,n=line:match("^base (%d+) (%d+) (%d+)$")
        g,c,n=R.decimal(g),R.decimal(c),R.decimal(n)
        if generation~=1 or head()~=0 or not g or g<2 or not c or not n or n>c then
            return false
        end
        generation,cut,loading=g,c,n
    elseif #frozen<loading then
        local r=R.parse(line)
        local prev=frozen[#frozen]
        if not r or r.kind=="Delete" or rows[r.key] or r.g>=generation or r.n>cut
           or (prev and prev.n>=r.n) then return false end
        rows[r.key]=r
        frozen[#frozen+1]=r
    elseif line:match("^removed ") then
        local marker,reads=inputs.split(line)
        if not marker then return false end
        local key,n=marker:match("^removed ([%w_-]+) (%d+)$")
        n=R.decimal(n)
        if not n or n==0 or n>cut or rows[key] or removed[key] then return false end
        removed[key],removedReads[key]=n,reads
    else
        if line~="seal "..cut then return false end
        loading=nil
    end
    return true
end

-- Each step copies a single frozen row. The final swap includes all writes
-- accepted since the cut, bounded by the eight-event tail of this experiment.
local function step()
    if not copying then return "idle" end
    if copying==0 then storage.stage(manifest()) end
    if copying<#frozen then
        copying=copying+1
        storage.stage(R.encode(frozen[copying]))
        return "copied "..copying
    end
    if copying<#frozen+#markers then
        copying=copying+1
        storage.stage(markers[copying-#frozen])
        return "copied "..copying
    end
    storage.stage("seal "..cut)
    for _,r in ipairs(events) do storage.stage("publish "..generation.." "..r.body) end
    storage.install()
    markers={}
    copying=nil
    return "installed "..head()
end

local filters={["*"]=true,Recovered=true,Stopped=true,Installed=true,
               Create=true,Change=true,Delete=true}
return function(request,replay)
    if replay then
        if request==nil then return loading==nil end
        if loading or request:match("^base ") then return restore(request) end
    end
    local verb,g,body=request:match("^(%a+) (%d+) (.*)$")
    if not verb then return "invalid" end
    if R.decimal(g)~=generation then return current() end
    if verb=="publish" then
        if #body>448 then return "invalid" end -- room for framing and versions
        local r=R.row(generation,head()+1,body)
        if not r or (not storage.named and (r.reads or r.key:find("_"))) then return "invalid" end
        local old=ids[r.id]
        if old then return old.body==body and "seen "..old.n or "conflict" end
        local conflict=R.check(rows,r)
        if conflict then return conflict end
        if #events==8 then return "full" end
        if not replay then storage.persist(request) end
        R.apply(rows,r)
        if storage.named then
            if r.kind=="Delete" then removed[r.key],removedReads[r.key]=r.n,r.reads
            elseif r.kind=="Create" then removed[r.key],removedReads[r.key]=nil,nil end
        end
        events[#events+1],ids[r.id]=r,r
        return replay or "stored "..r.n
    elseif verb=="next" and not replay then
        local cursor,kind,owner=body:match("^(%d+) ([%a*]+) ([23*])$")
        cursor=R.decimal(cursor)
        if not filters[kind] or not cursor or cursor>head() then return "invalid" end
        if cursor<cut then return current() end
        for i=cursor-cut+1,#events do
            local e=events[i]
            if (kind=="*" or kind==e.kind) and (owner=="*" or owner==e.owner) then
                return e.n.." "..e.body
            end
        end
        return "empty"
    elseif verb=="snapshot" and not replay then
        if body=="head" then return manifest() end
        local r=frozen[R.decimal(body)]
        return r and R.encode(r) or "invalid"
    elseif verb=="compact" and body=="begin" then
        if copying or #events==0 then return "busy" end
        -- The boundary itself is durable. After a crash before rename, replay
        -- recreates this frozen set and copying restarts from the first row.
        if not replay then storage.persist(request) end
        frozen=R.freeze(rows)
        for key,n in pairs(removed) do
            markers[#markers+1]=("removed %s %d"):format(key,n)..inputs.encode(removedReads[key])
        end
        table.sort(markers)
        generation,cut,events,ids,copying=generation+1,head(),{},{},0
        return replay or manifest()
    elseif verb=="compact" and body=="step" and not replay then
        return step()
    elseif verb=="reset" and body=="fixture" then
        if copying then return "busy" end
        if not replay then storage.persist(request) end
        generation,cut,events,ids,rows,frozen=generation+1,0,{},{},{},{}
        removed,removedReads,markers={},{},{}
        return replay or current()
    end
    return "invalid"
end
