-- A document is a view of the existing owner session. The same serialized
-- command that checks the two cursors performs the edit or merge.
local api,bridge,open,value,inputs,formulas,fixed,exists,label=...
local function sorted(t)
    local keys={}
    for k in pairs(t) do keys[#keys+1]=k end
    table.sort(keys)
    return keys
end

local function text(v)
    if v==nil then return "—" end
    if type(v)~="table" then return tostring(v) end
    if v.frame then return ("%s %s · frame %s"):format(v.value,v.unit,v.frame) end
    if v.purpose then return v.purpose end
    if v.available then return ("%s ns available"):format(v.available) end
    return v.kind or "Binding"
end

local function fresh(prefix)
    local used={}
    for _,name in ipairs(api.spaces()) do used[name]=true end
    if not used[prefix] then return prefix end
    for i=2,10000 do
        local name=prefix.."-"..i
        if not used[name] then return name end
    end
    error("Choose a different name.")
end

local function reason(change,base,parent,draft)
    local problems={}
    for _,dep in ipairs(sorted(change.stale or {})) do
        local v=change.stale[dep]
        local was=base.rows[dep]
        local message=dep:gsub("^_calc%-","Function for ").." (read version "..v.read..")"
        if dep:match("^_calc%-") then
            if v.parent and v.parent~=v.read then message=message.." differs from parent version "..v.parent.."." end
            if v.fork and v.fork~=v.read then message=message.." differs from draft version "..v.fork.."." end
        elseif v.program then
            message=message..", program now "..v.program
        else
            if v.parent and (not was or was.version~=v.parent) then
                message=message.." changed in the parent, "..text(value(was)).." → "..text(parent[dep]).." (version "..v.parent..")."
            end
            if v.fork and v.fork~=v.read then
                message=message..", draft now "..text(draft[dep]).." ("..v.fork..")"
            end
        end
        problems[#problems+1]=message
    end
    if #problems>0 then return table.concat(problems," · ") end
    return ({
        changed="The parent changed this field. Review both values before starting a new fork.",
        occupied="The parent created this field independently.",
        deleted="This field was deleted in the parent. Publishing cannot bring it back.",
        already="The parent already has this change.",
        inputs="Publish the changed inputs first, then review this result.",
        managed="A formula or service owns this field.",
        untracked="The parent moved and this change has no recorded inputs.",
        ready="Select this change to publish it. Other fields stay in your draft."
    })[change.status]
end

local function inspect(name)
    local info=api.info(name)
    local special=info.actor or info.ledger or bridge.liveSpaces[name] or info.station
    local current=api.show(name)
    local result={name=name,rows={},forkable=not special,editable=false}
    if special then
        for _,k in ipairs(sorted(current)) do
            result.rows[#result.rows+1]={key=k,draft=text(current[k]),status="Read only"}
        end
        return result
    end
    local s=open(name)
    local f,base=s.state(),s.base
    local parent=base and api.show(base.parent) or {}
    local p=base and open(base.parent).state()
    result.stamp=table.concat({f.g,f.n,p and p.g or 0,p and p.n or 0},"-")
    result.parent=info.parent
    result.editable=base~=nil
    local changes=base and api.diff(name) or {}
    local keys={}
    for _,set in ipairs({current,parent,changes,base and base.rows or {}}) do
        for k in pairs(set) do if k:match("^[%w-]+$") then keys[k]=true end end
    end
    for _,k in ipairs(api.formula(name)) do keys[k]=true end
    for _,k in ipairs(sorted(keys)) do
        local ch=changes[k]
        local old=base and base.rows[k]
        local reads=api.reads(name,k)
        local manual=formulas.manual(f,k)
        local computed=manual or (reads and next(reads)~=nil)
        if base and manual and current[k]~=nil and (not ch or ch.status=="already") then
            local stale=inputs.validate(name,k,reads or {},base,f,p)
            if stale then ch={status="stale",stale=stale} end
        end
        local row={key=k,draft=text(current[k]),present=current[k]~=nil,
                   writable=base~=nil and not computed and not formulas.managed(f,k),
                   status=base and "Unchanged" or "Saved"}
        if manual then
            -- Decide which *saved* function the owner will see and fund.
            -- Never carry a grant across a fork or a change of source.
            local newer=false
            if base then
                for dep,v in pairs(ch and ch.stale or {}) do
                    local inherited=base.rows[dep]
                    if v.parent and ((inherited and inherited.version~=v.parent)
                       or (not inherited and (p.rows[dep] or (p.removed[dep] or 0)>base.n))) then newer=true end
                end
                local original=formulas.manual(base,k)
                if original and original.version==manual.version and
                   inputs.version(p,manual.key)~=manual.version then newer=true end
            end
            local recipe=api.formula(newer and base.parent or name,k)
            if recipe and recipe.mode=="manual" then
                row.source=recipe.source
                row.newFork=newer
                row.sponsor=not newer and recipe.sponsor or nil
                row.left=newer and 0 or recipe.left
                row.spent=newer and 0 or recipe.spent
                row.detail=recipe.status=="current" and "Saved Fennel result." or "Manual Fennel formula."
                if not base then row.status=recipe.status end
            else
                row.detail="The parent no longer has this manual function."
            end
        end
        if base then
            row.base=text(value(old))
            row.parent=text(parent[k])
            if ch then
                row.status=ch.status=="inputs" and "Inputs first" or ch.status
                row.detail=reason(ch,base,parent,current)
                if ch.status=="ready" then
                    row.status=({create="Added",change="Edited",delete="Removed"})[ch.action]
                    row.ready=not fixed[base.parent]
                    if not row.ready then row.detail="Installed programs are read only." end
                end
            elseif (old and old.version)~=(p.rows[k] and p.rows[k].version) then
                row.status="Parent edit"
                row.detail="The parent moved since you forked it. Your copy keeps the earlier value."
            end
        end
        if computed and not row.detail then row.detail="Derived result. Edit its inputs instead." end
        result.rows[#result.rows+1]=row
    end
    return result
end

local function example()
    local seed=require("fennel").dofile("mac/quote.fnl")
    return seed(api,fresh("sample-prices"),fresh("sample-quote"))
end

local orbit
local function renderer()
    if not orbit then orbit=require("fennel").dofile("mac/orbit.fnl")(api,exists,label,fresh) end
    return orbit
end
function api.sphere(...) return renderer().sphere(...) end
bridge.available.sphere=true

function api.document(action,name,stamp,...)
    if action=="orbit" then
        label(name)
        return renderer().pair(name)
    end
    if action=="example" then return inspect(example()) end
    local doc=inspect(name)
    if action=="open" then return doc end
    assert(doc.stamp and doc.stamp==stamp,"The draft or parent changed. Refresh and review again.")
    if action=="fork" then
        local target=...
        assert(doc.forkable and type(target)=="string" and not exists(target),"Choose a new Space name.")
        api.fork(name,target)
        return inspect(target)
    end
    assert(doc.editable,"Fork this Space before editing.")
    local map={}
    for _,row in ipairs(doc.rows) do map[row.key]=row end
    local message
    if action=="put" or action=="add" or action=="remove" then
        local key,v=...
        assert(not map[key] or map[key].writable,"This field is managed or computed.")
        if action=="add" then assert(not map[key] or not map[key].present,"Field already exists. Use Edit.") end
        if action=="remove" then api.remove(name,key) else api.put(name,key,v) end
        message="Saved to "..name..". The parent is unchanged."
    elseif action=="publish" then
        local keys={...}
        for _,key in ipairs(keys) do
            assert(map[key] and map[key].ready,"A selection is no longer ready. Refresh and review.")
        end
        local results=api.merge(name,keys)
        local reports={}
        for _,key in ipairs(keys) do
            local status=results[key]
            if status:match("^stored ") or status:match("^seen ") then status="published" end
            reports[#reports+1]=key.." · "..status
        end
        message=table.concat(reports,", ")
    elseif action=="calculate" then
        local key,sponsor,amount=...
        local row=assert(map[key],"Select a manual formula.")
        assert(row.source,"No manual formula available.")
        label(sponsor)
        assert(not row.sponsor or row.sponsor==sponsor,"Another sponsor owns this grant.")
        amount=tonumber(amount)
        assert(math.type(amount)=="integer" and amount>=0 and row.left+amount>0 and
               amount<=1000000-row.left,"Give this function a balance of 1 to 1000000 instructions.")
        if row.newFork then
            local target=fresh(name:sub(1,26).."-revised")
            api.fork(doc.parent,target)
            name=target
        end
        if amount>0 then api.fund(name,key,sponsor,amount) end
        local run=api.recompute(name,key)
        message=("%s · %s charged, %s left · %s"):format(sponsor,run.charged,run.left,
            run.reason and ("No result saved. "..run.reason) or ("Saved "..key.." in this draft."))
    else error("Unknown document action.") end
    local nextView=inspect(name)
    nextView.message=message
    return nextView
end

-- Compact one-line reply to the AppKit client. Arguments travel as
-- individual validated tokens. Only explicit Recompute runs a saved function.
local function json(v)
    if type(v)=="boolean" then return tostring(v) end
    if type(v)=="table" then
        local out={}
        if v[1] then
            for i,item in ipairs(v) do out[i]=json(item) end
            return "["..table.concat(out,",").."]"
        end
        for k,item in pairs(v) do
            out[#out+1]=json(k)..":"..(k=="rows" and #item==0 and "[]" or json(item))
        end
        return "{"..table.concat(out,",").."}"
    end
    return '"'..tostring(v):gsub('[%c"\\]',function(c) return ("\\u%04x"):format(c:byte()) end)..'"'
end
api["document-json"]=function(...)
    local ok,r=pcall(api.document,...)
    print("CadetDocument "..json(ok and r or {error=tostring(r):gsub("^.-:%d+: ","")}))
end
bridge.available.document=true
bridge.available["document-json"]=true
