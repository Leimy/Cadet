-- A document is a view of the existing owner session. The same serialized
-- command that checks the two cursors performs the edit or merge.
local api,bridge,open,value,inputs,write,formulas,fixed,exists=...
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

local function product(rows)
    local a,b=rows.units,rows.rate
    -- Keep multiplication inside signed 64-bit integer range.
    if math.type(a)=="integer" and math.type(b)=="integer" and
       a>=0 and b>=0 and (b==0 or a<=math.maxinteger//b) then return a*b end
end

-- This is an explicit built-in calculation. Never replay arbitrary Fennel
-- from a document, or infer executable code from a read set.
local function calculate(name)
    local s=open(name)
    local state=s.state()
    local total=assert(product(api.show(name)),"Expected nonnegative integer units and rate within range.")
    assert(not formulas.managed(state,"total"),"The total belongs to a formula.")
    local reads={}
    for _,input in ipairs({"units","rate"}) do inputs.observe(reads,state,input) end
    write(s,"total",total,state.rows.total,nil,reads)
    formulas.refresh(s)
end

local function reason(change,key,base,parent,draft)
    local problems={}
    for _,dep in ipairs(sorted(change.stale or {})) do
        local v=change.stale[dep]
        local was=base.rows[dep]
        local message=dep.." (read version "..v.read..")"
        if v.program then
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
    local totalChange=changes.total
    local fromParent=false
    if base then
        for _,k in ipairs({"units","rate"}) do
            local old,now=base.rows[k],p.rows[k]
            if (old and old.version)~=(now and now.version) then fromParent=true end
        end
        local source=fromParent and parent or current
        local state=fromParent and p or f
        local reads=api.reads(name,"total") or {}
        -- A fork can inherit an earlier quote. A change to an input can
        -- invalidate it even before the draft has touched the total.
        local quote=reads.units and reads.rate and #sorted(reads)==2
        if current.total and quote and not totalChange then
            local stale=inputs.validate(name,"total",reads,base,f,p)
            if stale then
                totalChange={status="stale",stale=stale}
                changes.total=totalChange
            end
        end
        if product(source) and not formulas.managed(state,"total") and
           (not current.total or (quote and totalChange and totalChange.status=="stale")) then
            result.calculation=("%s × %s = %s"):format(source.units,source.rate,product(source))
            result.newFork=fromParent
        end
    end
    for _,k in ipairs(sorted(keys)) do
        local ch=changes[k]
        local old=base and base.rows[k]
        local reads=api.reads(name,k)
        local computed=reads and next(reads)~=nil
        local row={key=k,draft=text(current[k]),present=current[k]~=nil,
                   writable=base~=nil and not computed and not formulas.managed(f,k),
                   status=base and "Unchanged" or "Saved"}
        if base then
            row.base=text(value(old))
            row.parent=text(parent[k])
            if ch then
                row.status=ch.status
                row.detail=reason(ch,k,base,parent,current)
                if ch.status=="ready" then
                    row.status=({create="Added",change="Edited",delete="Removed"})[ch.action]
                    row.ready=not fixed[base.parent]
                    if not row.ready then row.detail="Installed programs are read only." end
                    -- The generic merge supports what-if computations. This
                    -- UI publishes a quote only after its inputs are public.
                    if k=="total" and reads and reads.units and reads.rate and
                       (parent.units~=current.units or parent.rate~=current.rate) then
                        row.ready=false
                        row.status="Inputs first"
                        row.detail="Publish the changed units or rate first, then review the total."
                    end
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
    local name=fresh("sample-prices")
    api.new(name)
    api.put(name,"units",7)
    api.put(name,"rate",6)
    api.put(name,"note","draft")
    local fork=fresh("sample-quote")
    api.fork(name,fork)
    calculate(fork)
    api.put(fork,"memo","private")
    api.put(fork,"note","computed")
    api.remove(name,"note")
    api.compact(name)
    api.put(name,"rate",8)
    return fork
end

function api.document(action,name,stamp,...)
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
        assert(doc.calculation,"Review the current inputs before recomputing.")
        if doc.newFork then
            local target=fresh(name:sub(1,26).."-revised")
            api.fork(doc.parent,target)
            message="Used current parent inputs. Other edits remain in "..name.."."
            name=target
        else
            message="Calculated in the draft. Nothing has been published."
        end
        calculate(name)
    else error("Unknown document action.") end
    local nextView=inspect(name)
    nextView.message=message
    return nextView
end

-- Compact one-line reply to the AppKit client. Arguments travel as
-- individual validated tokens. No document value is evaluated as code.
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
