-- Read-only owner mount of the display guest's two typed Spaces. Never
-- retain a directory across requests. The guest sends one cut and suffix.
local api,request=...
local live=os.getenv("CADET_LIVE") and {station=true,outputs=true} or {}

local image=os.getenv("CADET_IMAGE_ID") and dofile("mac/image.lua")
if image then
    live.render=true
    if not os.getenv("CADET_ORBIT") then live.mandelbrot=true end
end
local function snapshot(name)
    if image and (name=="render" or live.mandelbrot and name=="mandelbrot") then
        local s=image.snapshot()
        s.name=name
        return s,{}
    end
    local header,lines=request("space "..name.."\n"):match("^([^\n]+)\n(.*)$")
    if header=="refuel display" then
        error(":"..name.." needs :display CPU time. Check (c.balance :desktop). "..
              "With 250 ms available, run (c.refuel :display :desktop 250) and retry.",0)
    end
    local boot,a,first,b,second,c,third,cut,cursor=header:match("^ok (b%x+) (%S+) (%d+) (%S+) (%d+) (%S+) (%d+) (%d+) (%d+)$")
    assert(boot,"guest Space unavailable ("..header..")")
    local result={name=name,source="guest",boot=boot,cut=tonumber(cut),cursor=tonumber(cursor),
                  rows={},events={}}
    for line in lines:gmatch("[^\n]+") do
        local actor,action,n,g,serial,data=line:match("^([a-z0-9-]+) (%a+) (%d+) (%d+) (%d+) *(.*)$")
        assert(actor,"invalid Space event")
        local version=boot.."-"..n
        local row
        if action~="Delete" then
            local service,unit,value,purpose=data:match("^([%w-]+) ([%w/]+) (%d+) (.+)$")
            assert(service,"missing service description")
            row={actor=actor,boot=boot,generation=tonumber(g),version=version,
                 service=service,unit=unit,purpose=purpose}
            if name=="outputs" then
                row.value,row.frame=tonumber(value),tonumber(serial)
            end
        end
        result.rows[actor]=row
        table.insert(result.events,{key=actor,action=action,version=version,cursor=tonumber(n),
                                   generation=tonumber(g),value=row})
    end
    return result,{[a]=tonumber(first),[b]=tonumber(second),[c]=tonumber(third)}
end

-- Dispatch reads through the ordinary Space API. No hidden Mac journal
-- and no local fall-through if the guest is exhausted.
local spaces,where,info,show,get,history=api.spaces,api.where,api.info,api.show,api.get,api.history
function api.spaces()
    local list=spaces()
    for name in pairs(live) do table.insert(list,name) end
    table.sort(list)
    return list
end
function api.where(name)
    if not live[name] then return where(name) end
    if image and (name=="mandelbrot" or name=="render") then return api.info(name) end
    return {name=name,source="guest",lifetime="boot",access="read"}
end
function api.info(name)
    if not live[name] then return info(name) end
    local s=snapshot(name)
    s.events,s.rows=nil,nil
    return s
end
function api.snapshot(name)
    if not live[name] then
        local s=info(name)
        return {name=name,source="host",rows=show(name),generation=s.generation,cursor=s.cursor}
    end
    local s=snapshot(name)
    s.events=nil
    return s
end
function api.show(name)
    if not live[name] then return show(name) end
    return snapshot(name).rows
end
function api.get(name,key)
    if not live[name] then return get(name,key) end
    local s,life=snapshot(name)
    if type(key)~="table" then return s.rows[key] end
    local state=life[key.actor]
    if not state or s.boot~=key.boot or state%2~=0 or state//2+1~=key.generation then
        return nil,"stale"
    end
    local row=s.rows[key.actor]
    if not row then return nil,"pending" end
    assert(row.generation==key.generation,"inconsistent guest snapshot")
    return row
end
function api.history(name,key)
    if not live[name] then return history(name,key) end
    local s=snapshot(name)
    local h={boot=s.boot,cut=s.cut,cursor=s.cursor,entries={}}
    for _,event in ipairs(s.events) do
        if event.key==key then table.insert(h.entries,event) end
    end
    return h
end
return live
