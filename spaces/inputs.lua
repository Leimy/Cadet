-- A read set travels in the same journal frame as the write. Positive
-- generations name rows. Generation zero denotes a missing name and its
-- last deletion cursor. "*" records a scan, so additions also matter.
local M={}
local function version(state,key)
    local name,field=key:match("^@([a-z][a-z0-9-]*):([%w-]+)$")
    if name then return M.external(name,field) end
    local r=state.rows[key]
    return r and r.version or "0-"..(state.removed[key] or 0)
end
M.version=version
function M.encode(reads)
    if not reads then return "" end -- pre-tracking record
    local fields={}
    for key,v in pairs(reads) do fields[#fields+1]=key.."="..v end
    table.sort(fields)
    return "|"..table.concat(fields,",")
end
function M.split(line)
    local body,list=line:match("^([^|]+)|(.*)$")
    if not body then return line,nil end
    local reads={}
    for item in list:gmatch("[^,]+") do
        local key,v=item:match("^([%w_*-]+)=(.+)$")
        if not key then key,v=item:match("^(@[a-z][a-z0-9-]*:[%w-]+)=(.+)$") end
        if not v or (v~="mixed" and not v:match("^%d+%-%d+$")) or reads[key] then return nil end
        reads[key]=v
    end
    if M.encode(reads)~="|"..list then return nil end
    return body,reads
end

-- Conservatively attribute all earlier reads to each subsequent write.
-- A newer direct read cannot make a stale derived input fresh (or vice versa).
local function remember(reads,key,v)
    if reads[key] and reads[key]~=v then reads[key]="mixed" else reads[key]=v end
end
function M.observe(reads,state,key)
    remember(reads,key,version(state,key))
    local r=state.rows[key]
    if r and r.reads then
        for dep,v in pairs(r.reads) do
            if dep~=key then remember(reads,dep,v) end
        end
    end
end

function M.operation(name,row,removed)
    -- Journal operation IDs allow hyphens but no underscores. Keep the
    -- existing IDs for data forks and a distinct prefix for namespaces.
    local actor=name:match("^ns_(.+)$")
    local origin=actor and ("binding-"..actor) or ("from-"..name)
    return origin.."-"..(row and row.version or ("del-"..removed))
end

-- A manual result is a candidate for publication, so its parent must
-- already have each local input. An earlier selective merge has a new
-- parent version but preserves the exact operation identity.
function M.published(name,reads,f,p)
    for dep in pairs(reads) do
        local localrow,now=f.rows[dep],p.rows[dep]
        if (localrow and localrow.version)~=(now and now.version) and
           not (localrow and now and now.id==M.operation(name,localrow)) then return false end
    end
    return true
end

-- Compare with the fixed fork point. A fork-only input is allowed while
-- the parent still has its original version (a what-if computation).
-- Return versions in the parent's coordinate system for a nested merge.
function M.validate(name,output,reads,base,f,p)
    local stale,translated={},{}
    for key,observed in pairs(reads) do
        if key=="*" then
            translated[key]=observed
            for k in pairs(p.rows) do
                if not base.rows[k] and not reads[k] and k~=output then
                    stale[k]={read="absent",parent=version(p,k)}
                end
            end
            for k in pairs(f.rows) do
                if not reads[k] and k~=output then
                    stale[k]={read="absent",fork=version(f,k)}
                end
            end
        elseif key:sub(1,1)=="@" then
            -- A program dependency lives in its own named Space. Its
            -- version needs no translation into the work fork's parent.
            local current=version(f,key)
            if current~=observed or observed=="mixed" then
                stale[key]={read=observed,program=current}
            end
            translated[key]=observed
        else
            local inherited,now,localrow=base.rows[key],p.rows[key],f.rows[key]
            local parentV,forkV=version(p,key),version(f,key)
            local same
            if inherited then
                same=now and now.version==inherited.version
            else
                same=not now and (p.removed[key] or 0)<=base.n
            end
            -- A previous selective merge may already have installed this
            -- exact local input under a new version in the parent.
            if now and localrow and now.id==M.operation(name,localrow) then same=true end
            -- A new formula can take ownership before publishing its first
            -- result. The old input version alone no longer proves freshness.
            local def="_fn-"..key
            if (p.rows[def] or f.rows[def]) and not reads[def] then same=false end
            local calc="_calc-"..key
            if (p.rows[calc] or f.rows[calc]) and not reads[calc] then same=false end
            -- A draft cannot export a result under a different recipe.
            if key:match("^_calc%-") and (not now or parentV~=observed) then same=false end
            if not same or observed=="mixed" or (key~=output and forkV~=observed) then
                stale[key]={read=observed,parent=parentV,fork=forkV}
            end
            translated[key]=parentV
        end
    end
    return next(stale) and stale or nil,translated
end
return M
