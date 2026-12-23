-- The console only frames SQL for the resident guest and decodes its reply.
local session=...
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
return sql,book
