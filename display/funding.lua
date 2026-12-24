-- The live terminal shares the owner's existing Fennel session. A control
-- line is data, never Fennel source, even at a continuation prompt.
local c,bridge,caller=...
local offer

local function handle(line)
    local op,arg,ms=line:match("^(%a+) ([a-z0-9-]+) (%d+)$")
    local old=offer
    if caller()~="user" then return "denied" end
    if op~="view" and (not old or old.ref~=arg) then return "stale" end
    offer=nil
    local ledger=c.resolve("user","ledger")
    if not ledger or ledger.ledger~="host" or ledger.path~=c.where().."/sponsors.sqlite" then
        return "unbound"
    end
    local target,payer,preferred
    local status="ready"
    if op=="view" then
        target=c.display(arg)
        if target.generation~=tonumber(ms) or target.status=="retired" then return "stale" end
        preferred=target.sponsor or (arg=="display" and "desktop" or arg=="simulation" and "physics" or "time")
        payer=preferred
    else
        -- A click consumes just the offer it was painted with. Recheck the
        -- ledger binding, actor address and epoch before moving any credit.
        if old.version~=ledger.version then return "stale" end
        target,payer,preferred=old.target,old.payer,old.preferred
        local current=c.display(target.actor)
        if current.boot~=target.boot or current.generation~=target.generation or current.status=="retired" then
            return "stale"
        end
        if op=="grant" then
            status=c.refuel(target,payer,tonumber(ms),old.ref,old.epoch).status
        elseif op=="deposit" then
            status=c.deposit(payer,tonumber(ms),old.ref,old.epoch).status
        elseif op~="prev" and op~="next" and op~="refresh" then return "invalid" end
    end
    local names=c.accounts()
    -- Keep the default payer in the selector before its first deposit.
    local positions={}
    for i,name in ipairs(names) do positions[name]=i end
    if not positions[preferred] then names[#names+1]=preferred end
    local index=positions[payer] or #names
    if op=="next" then index=index%#names+1 end
    if op=="prev" then index=(index-2)%#names+1 end
    payer=names[index]
    local balance=positions[payer] and c.balance(payer) or {available=0,held=0,spent=0}
    local ref=bridge.id()
    offer={target=target,payer=payer,preferred=preferred,version=ledger.version,
           ref=ref,epoch=balance.generation or c["ledger-epoch"](payer)}
    return table.concat({status,ref,payer,#names,balance.available,balance.held,balance.spent}," ")
end

local read=io.read
io.read=function(...)
    if select("#",...)~=0 then return read(...) end
    while true do
        local line=read()
        if not line or line:sub(1,1)~="\30" then return line end
        local ok,result=pcall(handle,line:sub(2))
        bridge.desktop("funding "..(ok and result or "unavailable").."\n")
    end
end
