-- Console-side encoding only. All program records, permissions and revision
-- comparisons live on the guest. The console is the collection owner.
local api,label,new_id=...
local receipts=dofile("spaces/receipt_wire.lua")
local start,close,exchange=disk_open,disk_close,disk_exchange
disk_open,disk_close,disk_exchange=nil,nil,nil
local grants={"ok","funded","unfunded","active","duplicate","conflict","busy","ledger-error","reserve-empty","retired","reserved","settled","missing",
              "stale","returned","consumed","compacted","full","prepared","claimed"}
local outcomes={"ok","denied","missing","stale","conflict","exists","invalid","io-error","damaged"}
local fields="<I8I8I8I8I8c32c32c1024I8"
local function name(s)
    assert(#label(s)<=32,"program names have at most 32 bytes")
    return s
end
local function number(n)
    assert(math.type(n)=="integer" and n>=0,"expected a non-negative integer")
    return n
end
local function trim(s) return (s:gsub("%z+$","")) end
local function ledger() return api.where().."/sponsors.sqlite" end
local active,profile,retired
local function session(kind,filename,actors,decode)
    local service={}
    local hz,pid
    function service.open(mode,count)
        assert(not active,"close the current disk guest first")
        mode=mode or "hvf"
        assert(mode=="hvf" or mode=="tcg","choose :hvf or :tcg")
        local file=api.where()..filename
        local online
        hz,pid,online=start(kind=="sql" and file or ledger(),mode,file,kind=="sql",api.cpus(count))
        active,profile,retired=service,kind,false
        return {pid=pid,cpus=online,path=file,frequency=hz}
    end
    function service.close()
        assert(active==service,"guest is closed")
        active=nil
        hz,pid=nil,nil
        close()
        return "closed"
    end
    local function command(slot,ms,payer,ref,body)
        assert(active==service,"use (cadet."..kind..".open) first")
        local ok,header,reply=pcall(exchange,string.pack("<I8I8c41c41xxxxxx",slot,ms or 0,payer or "",ref or "")..(body or ""))
        if not ok then active=nil; error(header) end
        local status,id,blocked,a,b,c,count,_,pending,irqs=string.unpack("<I8I8I8I8I8I8I8I8I8I8",header)
        if #reply==0 then
            if kind=="sql" and slot==9 and status==9 then retired=true end
            local r={pid=pid,status=assert(grants[status+1]),pending=pending==1,requests=count,interrupts=irqs}
            if id~=0 then r.attempt=id end
            if kind=="sql" then
                local hub,book,funded,held,spent,available=string.unpack("<I8I8I8I8I8I8",header,81)
                if blocked==0 then r.machine_us={hub=hub*1000000//hz,ledger=book*1000000//hz} end
                if slot>=10 and slot<=12 then return r,header:sub(129) end
                if (slot==20 and (status==0 or status==13 or status==17))
                   or (slot==23 and (status==0 or status==6)) then
                    local epoch,code,ref=string.unpack("<I8I8c41",header,129)
                    if code~=0 or (status==0 and slot==23 and string.unpack("<I8",body,9)==1) then
                        return receipts.decode(code,epoch,id,available,trim(ref))
                    end
                end
                if slot==22 or slot==23 then
                    local result={sponsor=payer,status=r.status}
                    if r.status=="ok" or r.status=="busy" then
                        result.generation=string.unpack("<I8",header,129)
                        if slot==22 then result.outcome=trim(string.unpack("c41",header,145)) end
                    end
                    return result
                end
                if slot==6 or slot==7 or slot==20 or slot==21 then
                    r.sponsor,r.unit=payer,"ns"
                    -- An unavailable bookkeeper has supplied no balance.
                    if r.status=="ok" or r.status=="duplicate" or r.status=="conflict"
                       or r.status=="stale" or r.status=="full" then
                        if slot>=20 then r.generation=string.unpack("<I8",header,129) end
                        if slot==20 then r.outcome=trim(string.unpack("c41",header,145)) end
                        r.funded,r.held,r.spent,r.available=funded,held,spent,available
                    end
                    return r
                end
            end
            if blocked==0 then
                local ticks={a,b,c}
                r.remaining_us={}
                for i,k in ipairs(actors) do r.remaining_us[k]=ticks[i]*1000000//hz end
            else r.waiting=true end
            if kind=="sql" and slot>=13 then return r,header:sub(129) end
            if slot>=4 and status==0 then r.status=r.pending and "pending" or "idle" end
            return r
        end
        return decode(reply)
    end
    function service.status() return command(3) end
    function service.collect() return command(5) end
    function service.refuel(actor,sponsor,ms,ref)
        assert(number(ms)>=1 and ms<=250,"grant 1..250 milliseconds")
        for i,k in ipairs(actors) do
            if actor==k then return command(i-1,ms,label(sponsor),label(ref)) end
        end
        error("choose "..table.concat(actors,", "))
    end
    if kind=="sql" then
        local function deposit(slot,sponsor,ms,ref,seen,actor)
            assert(number(ms)>=1 and ms<=1000000000,"deposit 1..1000000000 ms")
            if seen==nil then seen=1 end
            assert(number(seen)>0,"expected a positive ledger epoch")
            local r=command(slot,ms,label(sponsor),label(ref),
                            string.pack("<I8I8c41xxxxxxx",seen,0,label(actor or "user")))
            r.ref,r.epoch,r.ms=ref,seen,ms
            return r
        end
        function service.deposit(...) return deposit(20,...) end
        function service.receipt(...) return deposit(22,...) end
        function service.balance(sponsor) return command(21,0,label(sponsor),"",string.rep("\0",64)) end
    end
    function service.fund(ref)
        assert(active==service,"open the disk first")
        local report={}
        for _,actor in ipairs(actors) do
            local sponsor=kind.."-"..actor
            local d=kind=="sql" and service.deposit(sponsor,100,ref)
                    or api.deposit(sponsor,100,label(ref),ledger())
            assert(d.status=="ok" or d.status=="duplicate",d.status)
            report[actor]=service.refuel(actor,sponsor,100,ref).status
        end
        return report
    end
    return service,command
end

local function program(reply)
    local code,rev,base,commit,size,key,origin,text,grant=string.unpack(fields,reply)
    local r={status=assert(outcomes[code+1],"invalid reply")}
    if code==0 then
        assert(size>=0 and size<=1024,"invalid source length")
        r.name,r.revision,r.commit=trim(key),rev,commit
        r.kind,r.language,r.source="program","fennel",text:sub(1,size)
        if base~=0 then
            r.parent,r.base,r.editable=trim(origin),base,grant==1
        end
    end
    return r
end
local disk,command=session("disk","/programs.raw",{"driver","editor","volume"},program)
local function request(who,op,key,revision,text,other,startAt,remove)
    assert(who=="owner" or who=="editor","choose :editor or :owner")
    assert(type(text)=="string" and #text<=1024,"expected up to 1024 bytes of source")
    local body=string.pack("<I8",who=="owner" and 1 or 0)..
        string.pack(fields,op,number(revision),number(startAt or 0),number(remove or 0),
                    #text,name(key),other or "",text,0)
    return command(4,#body,nil,nil,body)
end
function disk.create(key,text) return request("owner",1,key,0,text) end
function disk.fork(parent,child,rev) return request("owner",2,parent,rev,"",name(child)) end
function disk.read(who,key) return request(who,3,key,0,"") end
function disk.save(who,key,rev,text) return request(who,4,key,rev,text) end
function disk.publish(who,key,rev) return request(who,5,key,rev,"") end
function disk.grant(key,rev) return request("owner",6,key,rev,"") end
function disk.revoke(key,rev) return request("owner",7,key,rev,"") end
function disk.edit(who,key,rev,pos,n,text) return request(who,8,key,rev,text,nil,number(pos),number(n)) end
local sql,book,grants=assert(loadfile("sql/api.lua"))(session,label,new_id)
local function connected()
    if active then return profile,retired end
end
return disk,sql,book,grants,connected
