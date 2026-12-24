-- The console only frames SQL for the resident guest and decodes its reply.
local session,label,new_id=...
local fields="<"..("I8"):rep(13).."c1024I8"
local function decode(reply)
    local rc,n,auto,changes,reads,writes,flushes,deletes,db,journal,_,_,_,text=string.unpack(fields,reply)
    assert(n>=0 and n<=1024,"invalid SQLite reply")
    return {status=rc==0 and "ok" or "error",code=rc,text=text:sub(1,n),
            transaction=auto==0,changes=changes,reads=reads,writes=writes,flushes=flushes,
            deletes=deletes,db_bytes=db,journal_bytes=journal}
end
local sql,command=session("sql","/sqlite.raw",{"driver","sqlite"},decode)
local function request(op,text)
    assert(type(text)=="string" and #text<=1024 and not text:find("%z"),"expected up to 1024 bytes of SQL")
    local body=string.pack("<I8",1)..string.pack(fields,op,#text,os.time(),0,0,0,0,0,0,0,0,0,0,text,0)
    return command(4,#body,nil,nil,body)
end
function sql.exec(text) return request(1,text) end
function sql.flush() return request(2,"") end
function sql.kill() return command(9).status end
-- Private owner lane. A loan is a structured accounting record, never SQL
-- text from a clerk. Only the trusted namespace service receives this function.
local loan="<c41c41c41xxxxxI8I8I8I8I8"
local function book(slot,payer,ms,ref,t)
    local payload=string.pack(loan,t.peer or "",t.actor or "",t.ticket or "",ms,
                              t.spent or 0,t.returned or 0,t.frequency or 0,0)
    local r,data=command(slot,ms,payer,ref,payload)
    r.sponsor,r.ref=payer,ref
    if r.status=="reserved" or r.status=="settled" or r.status=="duplicate" then
        local peer,actor,ticket,amount,spent,left,hz,charge=string.unpack(loan,data)
        r.peer,r.actor,r.ticket=peer:match("^[^%z]+"),actor:match("^[^%z]+"),ticket:match("^[^%z]+")
        r.ms=amount
        if hz>0 then
            r.spent,r.returned,r.frequency,r.charge_ns=spent,left,hz,charge
        end
    end
    return r
end
-- The console supplies entropy, not authority. The book stores the first
-- ticket and returns it again on a matching retry. Keep it off the printed
-- receipt and never reconstruct a capability from a caller's table fields.
local direct,reserve,give,surrender,compact,inspect=13,14,15,16,17,18
local format="<I8I8c41Bxxxxxx"
local handles=setmetatable({},{__mode="k"})
local grants={}
local function target(actor)
    assert(actor=="driver" or actor=="sqlite","choose :driver or :sqlite")
    return actor=="driver" and 0 or 1
end
local function current(payer)
    local r,data=command(inspect,0,label(payer),"",string.pack(format,0,0,"",0))
    if r.status=="ok" then r.epoch=string.unpack("<I8",data) end
    return r
end
grants["ledger-epoch"]=function(payer)
    local r=current(payer)
    assert(r.epoch,r.status)
    return r.epoch
end
local function issue(op,payer,ms,ref,seen,actor,ticket)
    label(payer)
    if op~=compact then
        label(ref)
        assert(math.type(ms)=="integer" and ms>=1 and ms<=250,"grant 1..250 milliseconds")
    end
    local slot=(op==give or op==direct) and target(actor) or 0
    if seen==nil then
        local r=current(payer)
        if not r.epoch then return r end
        seen=r.epoch
    end
    assert(math.type(seen)=="integer" and seen>0,"expected a positive ledger epoch")
    local payload=string.pack(format,seen,slot,ticket or "",0)
    local r,data=command(op,ms,payer,ref,payload)
    r.sponsor,r.actor,r.epoch=payer,actor,seen
    local epoch,_,secret,delivery=string.unpack(format,data)
    if delivery~=0 then r.delivery=({"prepared","uncertain"})[delivery] end
    if op==compact then
        r.previous,r.epoch=seen,epoch>0 and epoch or nil
    else
        r.ref,r.ms=ref,ms
    end
    if op==reserve and (r.status=="reserved" or r.status=="duplicate") then
        handles[r]={payer=payer,ms=ms,ref=ref,epoch=seen,ticket=assert(secret:match("^[^%z]+"))}
    end
    return r
end
function sql.refuel(actor,payer,ms,ref,seen)
    return issue(direct,payer,ms,ref,seen,actor)
end
function grants.accounts()
    local result,after={},""
    repeat
        local reply,data=command(19,0,"",after)
        assert(reply.status=="ok","guest ledger unavailable: "..reply.status)
        local count=string.unpack("<I4",data,165)
        assert(count<=4,"invalid account page")
        for i=0,count-1 do
            local name=label(string.unpack("c41",data,i*41+1):match("^[^%z]+"))
            assert(name>after,"invalid account order")
            result[#result+1],after=name,name
        end
    until count<4
    return result
end
function grants.reserve(payer,ms,ref,seen)
    return issue(reserve,payer,ms,ref or new_id(),seen,nil,new_id())
end
function grants.owns(g) return handles[g]~=nil end
function grants.reconcile(actor,payer,ms,ref,seen,target)
    return command(23,ms or 0,label(payer),ref or "",
                   string.pack(format,seen or 0,target,label(actor),0))
end
function grants.give(actor,g)
    local h=handles[g]
    return issue(give,h.payer,h.ms,h.ref,h.epoch,actor,h.ticket)
end
function grants.surrender(g)
    local h=handles[g]
    return issue(surrender,h.payer,h.ms,h.ref,h.epoch,nil,h.ticket)
end
grants["forget-receipts"]=function(payer,seen)
    assert(math.type(seen)=="integer" and seen>0,"specify the closed generation to forget")
    local r=command(23,0,label(payer),"",string.pack(format,seen,0,"",0))
    r.epoch=seen
    return r
end
grants["compact-ledger"]=function(payer,seen) return issue(compact,payer,0,"",seen) end
return sql,book,grants
