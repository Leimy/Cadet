-- One reliable stream to the existing Cadet display worker. Guest tickets
-- name a generation and a frame. A replacement never inherits old pixels.
-- The checkout harness supplies an explicit transport. The app continues
-- to use the controller's native callbacks and AppKit event loop.
local adapter,handoff=...
local receive,send,clock_ms=adapter and adapter.receive or receive,
    adapter and adapter.send or send,adapter and adapter.clock_ms or clock_ms
local pack,unpack=string.pack,string.unpack
local function trim(s) return (s:gsub("%z+$","")) end
local function words(n) return "<"..("I8"):rep(n) end
local function fields(t) return table.concat(t," ") end
local magic,hz,pid,cpus,id=unpack(words(5),receive(40))
local online=not adapter and os.getenv("CADET_STATION") or adapter and adapter.peer
assert(magic==(online and 0x434144455416 or 0x434144455415) and cpus==(adapter and adapter.cpus or tonumber(os.getenv("CADET_CPUS"))) and hz>0)
local boot=("b%024x"):format(id)
local status={[0]="ok","funded","unfunded","active","duplicate","conflict","retired","restarted",
              "stale","busy","reserved","returned","consumed","compacted","full","rejected"}
local errors={[3]="invalid launch","storage unavailable","unknown actor","bind a drawing surface first",
              "surface already in use","invalid input","expected AArch64","source changed, rebuild first",
              "missing elf-aarch64","check program bindings"}
local sources={[0]="none","local-time","gravity","unix-time"}
local actors,ports,messages={},{},{}
for i=0,3 do
    local reason,kind,program,surface,image,name,ticks,attempt=unpack(words(2).."c48c48c16c48I8I8",receive(192))
    assert(reason<=13 and kind<=3 and (ticks==0)==(attempt==0))
    name=trim(name)
    if adapter then adapter.startup[i]={reason,kind,trim(program),trim(surface),trim(image),name,ticks,attempt} end
    if reason~=0 then
        if reason~=1 then messages[#messages+1]=errors[reason] or "invalid boot entry" end
        name=({[0]="display","clock","simulation",""})[i]
    end
    actors[i]={name=name,kind=kind,surface=reason==0 and trim(surface) or "",gen=0,seq=0,core=0,
        owners={[0]=name},dead=reason~=0,left=ticks,
        sponsor=ticks>0 and ({[0]="desktop","time","physics","time"})[i] or "-"}
    if adapter and not adapter.automatic then actors[i].surface="" end
    if name~="" then ports[name]=i end
end
local blocked,epoch,ticket,selection,answer=false,0,"-"
local command="<I8I8c41c41xxxxxxI8I8I8I8I8"
local function state(i)
    local a=actors[i]
    if a.dead then return "retired" end
    if blocked then return "waiting" end
    if a.left==0 then return a.sponsor=="-" and "unfunded" or "exhausted" end
    if i>0 and a.surface~="" and actors[0].left==0 then return "paused" end
    return "active"
end
local function report(result,attempt)
    local rows={fields{result,attempt or 0,pid,blocked and 1 or 0,cpus,boot,epoch,ticket}}
    for i=0,3 do
        local a=actors[i]
        if a.name~="" then rows[#rows+1]=fields{a.name,state(i),a.surface~="" and a.surface or "-",
            a.sponsor,a.left*1000000//hz,a.seq,a.gen+1,a.core} end
    end
    return table.concat(rows,"\n")
end
local blank=("\0"):rep(576)
local function show()
    local out=pack("<I8I8I8I8I8",pid,cpus,id,actors[0].left,actors[0].seq)
    for i=1,3 do
        local a=actors[i]
        out=out..pack("<c48c48c16I8I8I8c576",a.name,a.surface,state(i),a.seq,a.core,a.gen,
                      a.surface~="" and a.frame or blank)
    end
    present(out)
end
local function exchange(slot,n,payer,ref,op,seen,payload,target)
    if slot==6 then payload=pack("c48c48c48",actors[1].surface,actors[2].surface,actors[3].surface) end
    local a,b,c=actors[1].gen,actors[2].gen,actors[3].gen
    if target then a,b,c=table.unpack(target) end
    send(pack(command,slot,n or 0,payer or "",ref or "",a,b,c,op or 0,seen or 1)..(payload or ""))
    local code,attempt,flags,d,x,y,serial,size,z,g,h,j,e,t=unpack(words(13).."c40",receive(144))
    if slot==6 then selection={unpack(words(2).."c48c48c16",receive(128))} end
    epoch,ticket=e,trim(t)
    if ticket=="" then ticket="-" end
    blocked=flags&1~=0
    local left,gen={[0]=d,x,y,z},{[0]=0,g,h,j}
    for i=0,3 do
        local a=actors[i]
        assert(gen[i]==a.gen+((code==7 and n==i) and 1 or 0),"stale generation")
        a.gen=gen[i]
        if not blocked then a.left=left[i] end
        if i>0 and flags&(1<<i)~=0 then a.dead,a.surface,a.frame,a.core=true,"",nil,0 end
    end
    actors[0].seq=serial
    if code==1 then actors[slot].sponsor=payer end
    answer=nil
    if size==56+13*88 then answer=receive(size)
    elseif size~=0 then
        local mask=7
        if size==1752 or size==1880 then
            -- inspection replies include all three views
        else
            local m,c0,c1,c2,c3,version=unpack("<BBBBBc3",receive(8))
            assert(version=="\1DC" and m<8 and math.max(c0,c1,c2,c3)<cpus)
            assert(size==8+584*((m&1)+(m>>1&1)+(m>>2&1)), "wrong update length")
            mask=m
            size=size-8
            actors[0].core,actors[1].core,actors[2].core,actors[3].core=c0,c1,c2,c3
        end
        for i=1,3 do
            if mask&(1<<(i-1))~=0 then
                assert(size>=584)
                local a=actors[i]
                local stamp,frame=unpack("<I8c576",receive(584))
                size=size-584
                if not a.dead and stamp>>32==a.gen then
                    local seq=stamp&0xffffffff
                    assert(seq>=a.seq,"out of order drawing")
                    if seq>a.seq then a.frame,a.seq=frame,seq end
                end
            end
        end
        if size==128 then answer=receive(128) else assert(size==0) end
    end
    if adapter then adapter.answer,adapter.blocked,adapter.selection=answer,blocked,selection end
    return assert(status[code]),attempt
end
local function sample()
    local epoch=os.time()
    local t=os.date("*t",epoch)
    return (epoch<<20)+3600*t.hour+60*t.min+math.min(t.sec,59)
end
local due=0
local function tick()
    local when,mask,fast,running=clock_ms(),0,false,false
    for i=1,3 do
        local a=actors[i]
        if a.surface~="" then
            mask=mask|(1<<(i-1))
            if a.left>0 then running=true; fast=fast or a.kind==0 or a.kind==2 end
        end
    end
    exchange(4,sample()+mask*86400)
    show()
    due=blocked and when+200 or (actors[0].left>0 and running and when+(fast and 17 or 500) or nil)
end
local query=0
local function describe(slot,key)
    query=query+1
    assert(query<1<<32)
    local space=slot>=4
    if not space and actors[slot].dead then return "retired" end
    local token=space and query or actors[slot].gen<<32|query
    local k=key and (#key<=8 and unpack("<I8",pack("c8",key)) or -1) or 0
    local packet=pack(words(3),slot,token,k)
    local limit=clock_ms()+1000
    if blocked then exchange(8) end
    repeat
        if blocked then return "waiting" end
        if actors[0].left==0 then return "refuel display" end
        if not space and actors[slot].left==0 then return "refuel "..actors[slot].name end
        exchange(7,space and 0 or sample(),nil,nil,nil,nil,packet)
        if answer and answer:sub(1,16)==packet:sub(1,16) then
            local function binding(label,unit,v,purpose)
                label,unit,purpose=trim(label),trim(unit),trim(purpose)
                assert(label:match("^[a-z][a-z0-9-]*$") and unit:match("^[a-z0-9/]+$") and purpose:match("^[ -~]+$"))
                return fields{label,unit,v,purpose}
            end
            local rows={"ok"}
            if not space then
                for pos=17,73,56 do
                    local l,u,v,p=unpack("<c8c8I8c32",answer,pos)
                    if trim(l)~="" then rows[#rows+1]=binding(l,u,v,p) end
                end
            else
                local cut,cursor,a,b,c=unpack(words(5),answer,17)
                assert(cut<=cursor and cursor<=cut+10)
                local function owner(i) return actors[i].name~="" and actors[i].name or "-" end
                rows[1]=fields{"ok",boot,owner(1),a,owner(2),b,owner(3),c,cut,cursor}
                for i=0,12 do
                    local target,kind,version,stamp,l,u,v,p=unpack(words(4).."c8c8I8c32",answer,57+i*88)
                    if kind~=0 and (i>=3 or (version<=cut and kind~=3)) then
                        assert(target>=1 and target<=3 and kind<=3 and version>0 and version<=cursor and (i<3 or version==cut+i-2))
                        local generation=stamp>>32
                        local action=i<3 and "snapshot" or ({"Create","Change","Delete"})[kind]
                        local row=fields{assert(actors[target].owners[generation]),action,version,generation+1,stamp&0xffffffff}
                        rows[#rows+1]=row..(kind==3 and "" or " "..binding(l,u,v,p))
                    end
                end
            end
            return table.concat(rows,"\n")
        end
    until clock_ms()>=limit
    return "busy"
end
local networkActors={"nic","ipv4","udp","application"}
local function network(slot,value,payer,ref,op,seen,payload)
    local a,b,c=0,0,0
    if adapter then a,b,c=actors[1].gen,actors[2].gen,actors[3].gen end
    send(pack(command,slot,value or 0,payer or "",ref or "",a,b,c,op or 0,seen or 1)..(payload or ""))
    local code,attempt,e,session,pending,frames,received,irqs,answered,size,cutoffs,resumes=
        unpack(words(12),receive(96))
    assert(session==id)
    local turns={unpack(words(cpus),receive(8*cpus))}
    turns[cpus+1]=nil -- string.unpack returns the next byte offset too
    local rows={"",fields(turns)}
    local stopped
    for _,actor in ipairs(networkActors) do
        local left,grant,ticks,sponsor=unpack("<I8I8I8c41",receive(65))
        local state=left>0 and "active" or grant>0 and "exhausted" or "unfunded"
        if not stopped and left==0 then stopped=fields{state,actor,grant} end
        sponsor=trim(sponsor)
        rows[#rows+1]=fields{actor,state,sponsor=="" and "-" or sponsor,grant,ticks,left}
    end
    if adapter then
        if online then answered=online.counts().tx[1] end
        assert(frames<=answered and answered<=frames+1,"inconsistent network session")
        if slot==9 then
            rows[1]=fields{boot,pid,cpus,hz,pending,frames,received,irqs,answered,cutoffs,resumes}
            if online then rows[#rows+1]=fields{"peer",online.host,online.boot,online.cpus,0,online.resident and 1 or 0} end
            return table.concat(rows,"\n")
        end
        if online and size==-3 and slot==14 and pending>0 then return fields{"submitted",frames+1} end
    end
    if slot==9 then
        local f=assert(io.open(os.getenv("CADET_LIVE")..".station","r"))
        local host,remote,n,sent,failed=f:read("l"):match("^(%S+) (b%x+) (%d+) (%d+) ([01])$")
        f:close()
        assert(host==online)
        rows[1]=fields{boot,pid,cpus,hz,pending,frames,received,irqs,sent,cutoffs,resumes}
        rows[#rows+1]=fields{"peer",host,remote,n,failed,1}
        return table.concat(rows,"\n")
    end
    if slot<14 then
        epoch,ticket=e,"-"
        return report(assert(status[code]),attempt)
    end
    if size==-3 then return "submitted" end
    if size==-2 then return "none" end
    if size==-1 then return fields{"blocked",pending,stopped or "pending - 0"} end
    assert(size>=0 and size<=1472)
    return "data "..(receive(size):gsub(".",function(b) return ("%02x"):format(b:byte()) end))
end
local image=os.getenv("CADET_IMAGE_ID")
local follow=image and dofile("mac/image.lua").follow(network,clock_ms)
local nextPage,ready=nil,{}
local function request(line,bytes)
    if image and (line:match("^udp ") or line=="collect-udp") then return "invalid" end
    if bytes and line:match("^prompt ") then
        if os.getenv("CADET_WARM_DIR") or #bytes>2048 then return "Guest prompt unavailable." end
        send(pack(command,20,#bytes,"","",0,0,0,0,0)..bytes)
        local n=unpack("<I8",receive(8))
        if n==0 then return "Guest prompt stopped. Reopen Cadet for a fresh CPU grant.\n! " end
        assert(n>=3 and n<=4080)
        return receive(n)
    end
    if bytes and line:match("^udp ") then
        local port,size=line:match("^udp (700[01]) (%d+)$")
        if not online or not port or #bytes~=tonumber(size) then return "invalid" end
        return network(14,#bytes+((tonumber(port)-7000)<<16),nil,nil,nil,nil,bytes)
    end
    if online and line=="network" then return network(9) end
    if online and line=="collect-udp" then return network(15) end
    if bytes then
        send(pack(command,17,#bytes,"","",0,0,0,0,0)..bytes)
        local header=receive(24)
        local n=unpack("<I8",header,17)
        assert(n<=3968)
        return header..receive(n)
    end
    if line=="startup" then return table.concat(messages,"\n") end
    local p={}
    for s in line:gmatch("%S+") do
        if #s>40 or not s:match("^[a-z0-9-]+$") then return "invalid" end
        p[#p+1]=s
    end
    local verb,name=p[1],p[2]
    if verb=="vsock" and (#p==1 or #p==3) then
        local target=0
        if #p==3 then
            if name~=boot then return "stale" end
            target=math.tointeger(p[3])
            if not target or target<=0 then return "invalid" end
        end
        send(pack(command,18,target,"","",0,0,0,0,0))
        local was,now,generation=unpack(words(3),receive(24))
        if target~=0 then
            if was~=target then return "stale" end
            return now~=was and "restarted" or "limit"
        end
        return fields{boot,now,generation}
    end
    if verb=="book" and #p==8 then
        local op=tonumber(name)
        if not op or (op~=14 and (op<6 or op>11)) then return "invalid" end
        send(pack(command,16,tonumber(p[4]),p[3],p[5]=="-" and "" or p[5],tonumber(p[8]),0,0,op,tonumber(p[6]))..pack("c41",p[7]))
        return trim(receive(320)):match("^%s*(.-)%s*$")
    end
    if verb=="space" then return describe(assert(({station=4,outputs=5})[name])) end
    local slot=ports[name]
    if verb=="inspect" and slot and slot>0 then return describe(slot,p[3]) end
    local where=({grant=6,give=6,reserve=5,surrender=5,compact=3})[verb]
    local seen=1
    if where and p[where] and p[where]:match("^e[1-9]%d*$") then
        seen=math.tointeger(table.remove(p,where):sub(2))
        if not seen then return "invalid" end
    elseif where and verb~="grant" then return "invalid" end
    epoch,ticket=0,"-"
    if verb=="status" then return report(exchange(8)) end
    if verb=="epoch" or verb=="compact" then return report(exchange(8,0,name,nil,verb=="epoch" and 5 or 4,seen)) end
    if verb=="reserve" or verb=="surrender" then
        return report(exchange(8,tonumber(p[3]),name,p[4],verb=="reserve" and 1 or 3,seen))
    end
    if verb=="start" and not slot then
        for i=1,3 do if actors[i].dead then slot=i;break end end
        if not slot then return report("full") end
    end
    if (online or adapter) and (verb=="grant" or verb=="give") then
        for i,actor in ipairs(networkActors) do
            if name==actor then
                if #p==7 and (p[6]~=boot or p[7]~="g1") then return report("stale") end
                if #p~=5 and #p~=7 then return "invalid" end
                local receipt=network(9+i,tonumber(p[4]),p[3],p[5],verb=="give" and 2 or 0,seen)
                if follow and receipt:match("^funded ") then
                    ready[i]=true
                    if ready[1] and ready[2] and ready[3] and ready[4] then nextPage=0 end
                end
                return receipt
            end
        end
    end
    if not slot then return "invalid" end
    local a=actors[slot]
    if verb~="start" and name~=a.name then return report("stale") end
    local arity=({grant=5,give=5,kill=2,hide=2,present=3,restart=2})[verb]
    if adapter and verb=="restart" and (#p==3 or #p==5) then arity=3 end
    if arity and #p==arity+2 then
        if p[arity+1]~=boot or p[arity+2]~="g"..(a.gen+1) then return report("stale") end
        p[arity+2],p[arity+1]=nil,nil
    end
    if arity and #p~=arity then return "invalid" end
    local result,id="ok",0
    if (verb=="restart" or verb=="start") and slot>0 then
        if not a.dead then return report(a.name==name and "active" or "full") end
        local override=adapter and verb=="restart" and p[3]
        if override then
            if adapter.automatic then return "invalid" end
            for i=1,3 do if actors[i].surface==override then return "occupied" end end
        end
        result,id=exchange(6,slot,name,verb=="start" and "1" or "0")
        local reason,source,program,surface,image=table.unpack(selection)
        if reason~=0 then return "launch-error "..(errors[reason] or "invalid launch") end
        if result=="restarted" then
            a.name,a.surface,a.kind,a.dead,a.seq,a.core,a.frame,a.sponsor=name,override or trim(surface),source,false,0,0,nil,"-"
            ports[name],a.owners[a.gen]=slot,name
            due=0
            if verb=="start" then return report(result,id).."\nloaded "..fields{trim(program),trim(image),sources[source]} end
        end
    elseif a.dead then return report("retired")
    elseif verb=="kill" and slot>0 then
        result,id=exchange(5,slot)
        if result=="retired" then a.dead,a.surface,a.frame=true,"",nil end
    elseif verb=="present" and slot>0 then
        for i=1,3 do if i~=slot and actors[i].surface==p[3] then return "occupied" end end
        a.surface=p[3]
    elseif verb=="hide" and slot>0 then a.surface=""
    elseif verb=="grant" or verb=="give" then
        result,id=exchange(slot,tonumber(p[4]),p[3],p[5],verb=="give" and 2 or 0,seen)
    else return "invalid" end
    due=0
    return report(result,id)
end
if adapter then
    adapter.actors,adapter.ports,adapter.state=actors,ports,state
    adapter.boot,adapter.id,adapter.pid,adapter.hz=boot,id,pid,hz
    adapter.request,adapter.exchange,adapter.network=request,exchange,network
    if adapter.automatic then exchange(8) end
    return adapter
end
exchange(8)
local lab=os.getenv("CADET_WARM_DIR")
local generation=0
if handoff then
    assert(lab and not online and handoff.pid==pid and handoff.id~=id)
    generation=handoff.epoch
    tick()
    reply(fields{handoff.status,generation,handoff.image,pid,boot}.."\n")
end
-- Compare the immutable revision in the guest against a checked local build.
-- The command carries only the object name, never an address or executable.
local function approved(object,number)
    if tonumber(number)>255 then return end
    local f=io.open(lab.."/"..number.."/boot.elf","rb")
    if not f then return end
    local candidate=f:read(65537)
    f:close()
    if not candidate or #candidate<232 or #candidate>65536 then return end
    local offset=0
    local n
    repeat
        local packet=pack("<I8I8I8I8c48",2,1,offset,0,"."..object)
        local chunk=request("volume 80",packet)
        local status,revision
        status,revision,n=unpack(words(3),chunk)
        if status~=0 or revision~=1 or chunk:sub(25)~=candidate:sub(offset+1,offset+n) then return end
        offset=offset+n
    until n<3968
    if offset==#candidate then return offset end
end
while true do
    if due and clock_ms()>=due then tick() end
    if nextPage and clock_ms()>=nextPage then
        nextPage=follow()
        if not nextPage then follow=nil end
    end
    local alarm=nextPage and due and math.min(nextPage,due) or nextPage or due
    local line,bytes=wait_message(alarm and math.max(0,alarm-clock_ms()) or -1)
    if not line then break end
    local seen,object,number=line:match("^upgrade (b%x+) (elf%-%w%w%w%w%w%w) ([1-9]%d?%d?)$")
    if lab and not online and seen then
        local size=seen==boot and generation<16383 and approved(object,number)
        if not size then reply("rejected\n")
        else
            local lo,hi=unpack("<I8I8",pack("c16","."..object))
            send(pack(command,19,size,"","",lo,hi,0,id,0))
            local ticket=unpack("<I8",receive(8))
            local image,reason=ticket&255,(ticket>>8)&255
            assert(ticket>>16==generation+1 and reason<=2 and (reason~=0 or image==tonumber(number)))
            return assert(loadfile("mac/live.lua"))(nil,{pid=pid,id=id,epoch=generation+1,image=image,
                status=({"accepted","timeout","fault"})[reason+1]})
        end
    elseif line~="" then reply(request(line,bytes)..((line:match("^volume ") or line:match("^prompt ")) and "" or "\n")) end
end
