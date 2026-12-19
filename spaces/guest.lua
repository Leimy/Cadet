-- A single outstanding request pins an immutable set of version observations.
-- Only the hosted writer can publish a reply, after rechecking the fork.
local api,open,write,value,keyname,label,inputs,formulas=...
local boot,send,receive,stop=connect_guest,send_job,collect_guest,disconnect_guest
connect_guest,send_job,collect_guest,disconnect_guest=nil,nil,nil,nil
local save=save_image
save_image=nil
local hz,job,arch
local sequence=0
function api.connect(mode,kind)
    assert(not hz,"already connected")
    mode=mode or "hvf"
    assert(kind==nil or kind=="native","omit guest type for Lua or choose :native")
    local frequency,pid,machine=boot(mode,kind=="native")
    hz=frequency
    arch=machine
    return {mode=mode,pid=pid,frequency=hz,cpus=4,arch=arch}
end
function api.disconnect()
    stop()
    hz,job,arch=nil,nil,nil
end
local function exchange(operation,...)
    local ok,result=pcall(operation,...)
    if not ok then api.disconnect(); error(result) end
    return result
end
local keys={"units","rate"}
local function compile(text)
    local lua=require("fennel")["compile-string"](text,{allowedGlobals={}})
    local bytes=string.dump(assert(load(lua,"=fork","t",{})),true)
    assert(#bytes<=448,"compiled formula exceeds 448 bytes")
    return bytes
end

local function database(path)
    assert(type(path)=="string" and #path>0 and not path:find("%z"),"expected database path")
    return "'"..path:gsub("'","'\\''").."'"
end
local function account(command,sponsor)
    local pipe=assert(io.popen(command,"r"))
    local report=pipe:read("a")
    assert(pipe:close(),"SQLite account operation failed")
    local result={sponsor=sponsor,unit="ns"}
    for key,amount in report:gmatch("(%a+)=(%d+)") do result[key]=tonumber(amount) end
    assert(result.available,"missing balance")
    return result
end
function api.deposit(sponsor,ms,id,path)
    assert(math.type(ms)=="integer" and ms>=1 and ms<=1000000000,"deposit 1..1000000000 milliseconds")
    return account(("build/storage/store fund %s %s %d %s"):format(
        database(path),label(sponsor),ms,label(id)),sponsor)
end
function api.balance(sponsor,path)
    return account(("build/storage/store balance %s %s"):format(database(path),label(sponsor)),sponsor)
end

-- Export one consistent application revision while the REPL owns the Space.
-- The SQLite process receives the source and binary chunk over stdin.
function api.install(name,sponsor,ms,path)
    local formula=assert(api.formula(name,"total"),"define total first")
    label(sponsor)
    assert(math.type(ms)=="integer" and ms>=1 and ms<=250,"grant 1..250 milliseconds")
    local units,rate=api.get(name,"units"),api.get(name,"rate")
    assert(math.type(units)=="integer" and math.type(rate)=="integer","expected integer units and rate")
    local bytes=compile(formula.source)
    local command=("build/storage/store install %s %s %d %d %s %d"):format(
        database(path),label(name),units,rate,sponsor,ms)
    local pipe=assert(io.popen(command,"w"))
    local ok,err=pipe:write(string.pack("<s4s4",formula.source,bytes))
    local closed=pipe:close()
    assert(ok,err)
    assert(closed,"SQLite installation failed. Check the path and run ./storage/build.sh first")
    return name
end
local function image(path)
    local file=assert(io.open(path,"rb"))
    local bytes=file:read(65537)
    file:close()
    assert(bytes and #bytes<=65536,"expected a 1..65536 byte image")
    return bytes
end
function api.executable(name,machine,path)
    local key=keyname("elf-"..keyname(machine))
    local state=open(name).state()
    assert(state.room>0,"compact the program Space first")
    assert(not formulas.managed(state,key),"expected a plain executable slot")
    return api.put(name,key,save(image(path)))
end

-- Resolve both bindings once. The guest still checks the ELF itself.
local function resolve(name,env,machine)
    local deps={}
    local function field(space,key)
        local state=open(space).state()
        assert(not formulas.managed(state,key),"program selection needs ordinary records")
        deps["@"..space..":"..key]=inputs.version(state,key)
        return value(state.rows[key])
    end
    local requested=(env and field(env,"arch")) or field(name,"arch") or machine
    assert(requested==machine,"requested architecture does not match guest "..machine)
    local key="elf-"..machine
    local id=field(name,key)
    assert(type(id)=="string" and id:match("^elf%-%w%w%w%w%w%w$"),"missing "..key)
    return image(api.where().."/."..id),deps,id
end

local function prepare(name,key,sponsor,ms,text,program,env,machine)
    local s=open(name)
    assert(s.base,"choose a fork")
    keyname(key)
    assert(key~="units" and key~="rate","choose a separate output")
    label(sponsor)
    assert(math.type(ms)=="integer" and ms>=1 and ms<=250,"grant 1..250 milliseconds")
    local state=s.state()
    local def="_fn-"..key
    local formula=api.formula(name,key)
    local bytes,external,id
    if program then
        assert(not formula,"native output already has a stored formula")
        bytes,external,id=resolve(program,env,machine)
    else
        if formula then
            assert(not text,"omit source to use the saved formula")
            text=formula.source
        end
        assert(type(text)=="string","supply Fennel source or define the formula first")
        bytes=compile(text)
    end
    local args,dependencies={},{}
    for i,k in ipairs(keys) do
        local v=value(state.rows[k])
        assert(formulas.current(state,k) and math.type(v)=="integer","expected current integer "..k)
        args[i]=v
        dependencies[i]={}
        inputs.observe(dependencies[i],state,k)
    end
    return {s=s,key=key,dependencies=dependencies,target=inputs.version(state,key),
            program=program,external=external,image=id,definition=inputs.version(state,def),
            managed=formula~=nil,sponsor=sponsor},args,bytes
end
local function dispatch(name,key,sponsor,ms,text,program,env)
    assert(hz,"connect a guest first")
    assert(not job,"collect the pending result first")
    local j,args,bytes=prepare(name,key,sponsor,ms,text,program,env,arch)
    sequence=sequence+1
    local packet=string.pack("<i8i8i8i8i8",sequence,ms,args[1],args[2],#bytes)..bytes
    exchange(send,packet)
    j.grant,j.ticket=hz*ms//1000,sequence
    job=j
    return {ticket=sequence,space=name,output=key,sponsor=sponsor,program=program,image=j.image,arch=arch}
end
function api.submit(name,key,sponsor,ms,text)
    assert(not arch,"use cadet.spawn with the native guest")
    return dispatch(name,key,sponsor,ms,text)
end
function api.spawn(actor,sponsor,ms)
    assert(arch,"connect a native guest first")
    local b=api.bindings(actor)
    assert(b.work and b.program,"bind work and program for this actor")
    return dispatch(b.work,"total",sponsor,ms,nil,b.program,b.env)
end

local function publish(j,result,mask,out)
    local state=j.s.state()
    local def="_fn-"..j.key
    local reads=j.external or {}
    if j.managed then reads[def]=j.definition end
    for i,deps in ipairs(j.dependencies) do
        if mask & (1<<(i-1))~=0 then
            for k,v in pairs(deps) do
                reads[k]=reads[k] and reads[k]~=v and "mixed" or v
            end
        end
    end
    local current=state.rows[j.key]
    if inputs.version(state,def)~=j.definition or not formulas.matches(state,reads) or reads[j.key] then
        out.status="stale"
    elseif j.operation and current and current.id==j.operation then
        out.status,out.value="already",result
    elseif inputs.version(state,j.key)~=j.target then
        out.status="stale"
    elseif state.room==0 then
        out.status="full"
    else
        write(j.s,j.key,result,current,j.operation,reads)
        out.status,out.value="stored",result
        formulas.refresh(j.s)
    end
    return out
end

function api.collect()
    local j=assert(job,"no pending result")
    local packet=exchange(receive)
    job=nil
    local ticket,status,result,mask,spent,left=string.unpack("<i8i8i8i8i8i8",packet)
    assert(ticket==j.ticket and spent>=0 and left>=0 and spent+left==j.grant and
           mask>=0 and mask<=3 and status>=0 and status<=(arch and 3 or 2),"invalid guest response")
    local out={ticket=ticket,sponsor=j.sponsor,space=j.s.name,output=j.key,
               program=j.program,image=j.image,arch=arch,
               spent=spent,returned=left,frequency=hz}
    if status~=0 then
        out.status=status==1 and "exhausted" or status==3 and "invalid-elf" or "failed"
        return out
    end
    return publish(j,result,mask,out)
end

-- Capture both candidate input histories. The native read mask determines
-- which ones matter, possibly in a completely different REPL session.
local manifest="<s4s4s4s4s4s4s4s4"
function api.stage(actor,sponsor,ms,ref,path)
    local b=api.bindings(actor)
    assert(b.work and b.program,"bind work and program for this actor")
    local j,args,bytes=prepare(b.work,"total",sponsor,ms,nil,b.program,b.env,"aarch64")
    local metadata=string.pack(manifest,api.where(),j.program,j.image,j.target,j.definition,
        inputs.encode(j.external),inputs.encode(j.dependencies[1]),inputs.encode(j.dependencies[2]))
    local command=("build/storage/store stage %s %s %d %d %s %d %s"):format(
        database(path),b.work,args[1],args[2],sponsor,ms,label(ref))
    local pipe=assert(io.popen(command,"w"))
    local ok,err=pipe:write(string.pack("<s4s4",metadata,bytes))
    local closed=pipe:close()
    assert(ok,err)
    assert(closed,"staging failed. Use the same request ID only for identical work")
    return {space=b.work,request=ref,program=j.program,image=j.image,sponsor=sponsor}
end

local function observations(encoded)
    local body,reads=inputs.split("versions"..encoded)
    assert(body=="versions" and reads,"bad version manifest")
    return reads
end
function api.recover(name,ref,path)
    local s=open(name)
    assert(s.base,"choose the original work fork")
    local command=("build/storage/store fetch %s %s %s"):format(database(path),name,label(ref))
    local pipe=assert(io.popen(command,"r"))
    local packet=pipe:read("a")
    assert(pipe:close(),"cannot fetch native request")
    local status,revision,rest=packet:match("^([a-z]+) (%d+)\n(.*)$")
    assert(status,"invalid ledger response")
    local out={status=status,space=name,request=ref,revision=tonumber(revision)}
    if status~="published" then return out end
    local op,total,mask,charge,data=rest:match("^(native%-%x+) (%-?%d+) ([0-3]) (%d+)\n(.*)$")
    assert(op,"invalid receipt")
    local root,program,id,target,def,ext,units,rate,last=string.unpack(manifest,data)
    assert(last==#data+1 and root==api.where(),"wrong Space collection")
    out.program,out.image,out.charge_ns=program,id,tonumber(charge)
    if value(open(program).state().rows["elf-aarch64"])~=id then
        out.status="stale"
        return out
    end
    local j={s=s,key="total",operation=op,target=target,definition=def,
             external=observations(ext),dependencies={observations(units),observations(rate)}}
    return publish(j,tonumber(total),tonumber(mask),out)
end
