-- Trusted hosted session. Actor bindings are private to the session. Fork
-- data and ancestry persist independently of bindings and of parent history.
local R=dofile("spaces/records.lua")
local root,attach,create,list=space_root,attach_log,create_log,list_spaces
attach_log,create_log,list_spaces,space_root=nil,nil,nil,nil
local spaces,actors={},{}
local api={}
local function label(s)
    assert(type(s)=="string" and #s<=40 and s:match("^[a-z][a-z0-9-]*$"),
           "use a lowercase name of up to 40 letters, digits and hyphens")
    return s
end
local function keyname(s)
    assert(type(s)=="string" and #s<=64 and s:match("^[%w-]+$"),"invalid record name")
    return s
end
local function value(r)
    if not r then return nil end
    if not r.value then return r.body end
    local number=tonumber(r.value)
    if math.type(number)=="integer" and tostring(number)==r.value then return number end
    return r.value
end
local function origin(dir)
    local f,err,code=io.open(dir.."/origin","r")
    if not f then assert(code==2,err); return nil end
    local parent=label(f:read("l"))
    local g,n,count=assert(f:read("l")):match("^base (%d+) (%d+) (%d+)$")
    local base={parent=parent,g=tonumber(g)-1,n=tonumber(n),rows={}}
    for _=1,tonumber(count) do
        local r=assert(R.parse(f:read("l")))
        assert(r.g<=base.g and r.n<=base.n and not base.rows[r.key])
        base.rows[r.key]=r
    end
    assert(f:read("l")=="seal "..n and not f:read("l"))
    assert(f:close())
    return base
end
local function open(name)
    label(name)
    if spaces[name] then return spaces[name] end
    local dir=root.."/"..name
    local f=assert(io.open(dir.."/space.log","r"),"unknown Space: "..name)
    f:close()
    local store={named=true}
    local send=assert(loadfile("spaces/space.lua"))(store)
    attach(send,dir,store)
    local s={name=name,send=send,state=store.inspect,base=origin(dir)}
    spaces[name]=s
    return s
end
function api.spaces()
    local all=list()
    table.sort(all)
    return all
end
function api.info(name)
    local s=open(name)
    local state=s.state()
    return {name=name,generation=state.g,cursor=state.n,parent=s.base and s.base.parent,
            forkedAt=s.base and s.base.n,baseGeneration=s.base and s.base.g}
end
function api.fork(parent,name)
    label(name)
    local state=open(parent).state()
    local rows=R.freeze(state.rows)
    -- Child cursors continue above inherited versions, in a fresh generation.
    local seed={("base %d %d %d"):format(state.g+1,state.n,#rows)}
    for _,r in ipairs(rows) do seed[#seed+1]=R.encode(r) end
    seed[#seed+1]="seal "..state.n
    create(root,name,parent,seed)
    return api.info(name)
end
function api.show(name)
    local out={}
    for k,r in pairs(open(name).state().rows) do out[k]=value(r) end
    return out
end
function api.get(name,key) return value(open(name).state().rows[keyname(key)]) end
function api.compact(name)
    local s=open(name)
    local state=s.state()
    local g=state.g
    if not state.copying then
        if s.send("compact "..g.." begin")=="busy" then return api.info(name) end
        g=g+1
    end
    while s.state().copying do s.send("compact "..g.." step") end
    return api.info(name)
end

local function write(s,key,v,expected,id)
    keyname(key)
    local state=s.state()
    local body
    if v==nil then
        assert(expected,"cannot remove a missing record")
        body="Delete "..key.." "..expected.version
    else
        assert(math.type(v)=="integer" or type(v)=="string","expected integer or token")
        local text=tostring(v)
        assert(#text<=240 and text:match("^[%w_-]+$"),"expected one token of up to 240 characters")
        body=expected and ("Change "..key.." "..expected.version.." "..text)
                      or ("Create "..key.." "..state.g.." "..text)
    end
    id=id or ("local-"..state.g.."-"..(state.n+1))
    local result=s.send(("publish %d v2 %s %s"):format(state.g,id,body))
    if result=="full" then error("Space full. Use (cadet.compact :"..s.name..")") end
    assert(result:match("^stored ") or result:match("^seen "),result)
    return result
end
function api.put(name,key,v)
    assert(v~=nil,"use cadet.remove to delete a record")
    local s=open(name)
    write(s,key,v,s.state().rows[key])
    return api.get(name,key)
end
function api.remove(name,key)
    local s=open(name)
    return write(s,key,nil,s.state().rows[key])
end

-- Each actor owns a namespace and a coroutine. A job sees a view of the
-- binding chosen at dispatch. The host REPL is trusted, not a sandbox.
function api.bind(actor,slot,name)
    label(actor); label(slot); open(name)
    if not actors[actor] then
        local function loop(job,view)
            while true do job,view=coroutine.yield(pcall(job,view)) end
        end
        actors[actor]={bindings={},worker=coroutine.create(loop)}
    end
    actors[actor].bindings[slot]=name
    return name
end
function api.bindings(actor)
    local out={}
    for slot,name in pairs(assert(actors[actor],"unknown actor").bindings) do out[slot]=name end
    return out
end
function api.run(actor,slot,job)
    local a=assert(actors[actor],"unknown actor")
    local name=assert(a.bindings[slot],"unbound slot")
    local view={name=name,get=function(k) return api.get(name,k) end,
                put=function(k,v) return api.put(name,k,v) end,
                remove=function(k) return api.remove(name,k) end,
                show=function() return api.show(name) end}
    local r=table.pack(coroutine.resume(a.worker,job,view))
    assert(r[1],r[2])
    assert(r[2],r[3])
    return table.unpack(r,3,r.n)
end

-- Compare the exact inherited row, fork tip and current parent. The common
-- ancestor is independent of both live journals, including after compaction.
local function plan(name)
    local s=open(name)
    local base=assert(s.base,"main has no parent")
    local parent=open(base.parent)
    local p,f=parent.state(),s.state()
    local keys,changes={},{}
    for key in pairs(base.rows) do keys[key]=true end
    for key in pairs(f.rows) do keys[key]=true end
    for key in pairs(keys) do
        local was,now,want=base.rows[key],p.rows[key],f.rows[key]
        if (not was or not want or was.version~=want.version) and key:sub(1,1)~="@" then
            local op="from-"..name.."-"..(want and want.version or ("del-"..f.removed[key]))
            local status
            if now and want and now.id==op and now.value==want.value then status="already"
            elseif was and not now then status=want and "deleted" or "already"
            elseif was and now.version~=was.version then status="changed"
            elseif not was and now then status="occupied"
            elseif not was and (p.removed[key] or 0)>base.n then status="deleted"
            else status="ready" end
            changes[key]={status=status,base=value(was),parent=value(now),fork=value(want),
                          action=not want and "delete" or was and "change" or "create",
                          id=op,expected=now}
        end
    end
    return parent,changes
end
function api.diff(name)
    local _,changes=plan(name)
    for _,r in pairs(changes) do r.id,r.expected=nil,nil end
    return changes
end
function api.merge(name,keys)
    assert(type(keys)=="table" and #keys>0,"select a vector of record names")
    local parent,changes=plan(name)
    local results={}
    local needed=0
    for _,key in ipairs(keys) do
        keyname(key)
        assert(not results[key],"duplicate selection")
        results[key]="unchanged"
        if changes[key] and changes[key].status=="ready" then needed=needed+1 end
    end
    local state=parent.state()
    assert(needed<=state.room,"compact the parent or select fewer keys before merging")
    for _,key in ipairs(keys) do
        local r=changes[key]
        if r then
            results[key]=r.status=="ready" and write(parent,key,r.fork,r.expected,r.id) or r.status
        end
    end
    return results
end
function api.help()
    print([[
(cadet.spaces)                     (cadet.info :main)
(cadet.show :main)                 (cadet.put :main :units 7)
(cadet.fork :main :trial)          (cadet.bind :worker :work :trial)
(cadet.run :worker :work (fn [s] (s.put :total (* 6 (s.get :units)))))
(cadet.compact :main)              (cadet.diff :trial)
(cadet.merge :trial [:total])      (cadet.show :main)
(cadet.bindings :worker)           (cadet.remove :trial :units)
,help for Fennel commands. Ctrl-D exits. Bindings last for this session.]])
end
if #api.spaces()==0 then create(root,"main") end
api.bind("user","work","main")
cadet=api
if arg[#arg]=="--repl" then
    print("Cadet  |  "..root.."  |  user/work -> main  |  (cadet.help)")
end
