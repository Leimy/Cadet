-- A typed, durable Space backed by the selected ledger itself. No shadow
-- journal. One sponsor is the unit of both snapshot and compaction.
local api,caller,mount,hostExists=...
local spaces,where,info=api.spaces,api.where,api.info
local get,show,snapshot,compact=api.get,api.show,api.snapshot,api.compact

local function reader()
    local b=api.resolve(caller(),"ledger")
    if b and b.kind=="ledger" and b.rights.balance then return b end
end
function api.spaces()
    local list=spaces()
    if reader() then
        list[#list+1]=mount
        table.sort(list)
    end
    return list
end
local function description()
    local b=assert(reader(),"ledger balance right required")
    return {name=mount,source=b.ledger~="host" and "guest" or "host",ledger=b.ledger,
            lifetime="persistent",scope="sponsor",rights=b.rights,sponsor=b.sponsor}
end
function api.where(name)
    if name==mount then return description() end
    return where(name)
end
function api.info(name)
    if name==mount then return description() end
    return info(name)
end
-- Return only the account row. Console diagnostics can include the guest
-- PID, machine budgets and other actors' activity.
local function row(payer)
    local b=api.balance(payer)
    assert(b.status=="ok" and b.generation and b.generation>0,b.status)
    if b.funded==0 then return nil end
    return {sponsor=payer,ledger=b.ledger,generation=b.generation,unit=b.unit,
            funded=b.funded,available=b.available,held=b.held,spent=b.spent,forfeited=b.forfeited}
end
function api.get(name,key)
    if name~=mount then return get(name,key) end
    local b=assert(reader(),"ledger balance right required")
    if b.sponsor and b.sponsor~=key then return nil end
    -- One keyed lookup, without scanning the account directory. A granted
    -- name may predate even the creation of the hosted database.
    if b.ledger=="host" and not hostExists(b.path) then return nil end
    return row(key)
end
function api.show(name)
    if name~=mount then return show(name) end
    local b=assert(reader(),"ledger balance right required")
    local rows={}
    if b.ledger=="host" and not hostExists(b.path) then return rows end
    for _,payer in ipairs(api.accounts()) do rows[payer]=row(payer) end
    return rows
end
function api.snapshot(name,payer)
    if name~=mount then return snapshot(name) end
    local s=description()
    assert(payer,"choose one sponsor, e.g. (c.snapshot :ledger :time)")
    local b=assert(api.get(name,payer),"unknown account")
    s.sponsor,s.generation,s.rows=payer,b.generation,{[payer]=b}
    return s
end
function api.compact(name,payer,seen)
    if name~=mount then return compact(name) end
    local r=api["compact-ledger"](payer,seen)
    r.name,r.generation=mount,r.epoch
    return r
end
