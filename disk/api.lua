-- Console-side encoding only. All program records, permissions and revision
-- comparisons live on the guest. The console is the collection owner.
local api,label=...
local start,close,exchange=disk_open,disk_close,disk_exchange
disk_open,disk_close,disk_exchange=nil,nil,nil
local disk={}
local hz,pid
local actors={"driver","editor","volume"}
local grants={"ok","funded","unfunded","active","duplicate","conflict","busy"}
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
function disk.open(mode)
    mode=mode or "hvf"
    assert(mode=="hvf" or mode=="tcg","choose :hvf or :tcg")
    local file=api.where().."/programs.raw"
    hz,pid=start(ledger(),mode,file)
    return {pid=pid,cpus=4,path=file,frequency=hz}
end
function disk.close()
    hz,pid=nil,nil
    close()
    return "closed"
end
local function command(slot,ms,payer,ref,body)
    assert(hz,"use (cadet.disk.open) first")
    local header,reply=exchange(string.pack("<I8I8c41c41xxxxxx",slot,ms or 0,payer or "",ref or "")..(body or ""))
    local status,id,blocked,a,b,c,count,_,pending,irqs=string.unpack("<I8I8I8I8I8I8I8I8I8I8",header)
    if #reply==0 then
        local r={pid=pid,status=assert(grants[status+1]),pending=pending==1,requests=count,interrupts=irqs}
        if id~=0 then r.attempt=id end
        if blocked==0 then
            r.remaining_us={driver=a*1000000//hz,editor=b*1000000//hz,volume=c*1000000//hz}
        else r.waiting=true end
        if slot>=4 and status==0 then r.status=r.pending and "pending" or "idle" end
        return r
    end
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
function disk.status() return command(3) end
function disk.collect() return command(5) end
function disk.refuel(actor,sponsor,ms,ref)
    assert(number(ms)>=1 and ms<=250,"grant 1..250 milliseconds")
    for i,k in ipairs(actors) do
        if actor==k then return command(i-1,ms,label(sponsor),label(ref)) end
    end
    error("choose :driver, :editor or :volume")
end
function disk.fund(ref)
    assert(hz,"open the disk first")
    local report={}
    for _,actor in ipairs(actors) do
        local sponsor="disk-"..actor
        api.deposit(sponsor,100,label(ref),ledger())
        report[actor]=disk.refuel(actor,sponsor,100,ref).status
    end
    return report
end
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
return disk
