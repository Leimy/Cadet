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
return sql
