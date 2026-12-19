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
local function resolve(name,env)
    local deps={}
    local function field(space,key)
        local state=open(space).state()
        assert(not formulas.managed(state,key),"program selection needs ordinary records")
        deps["@"..space..":"..key]=inputs.version(state,key)
        return value(state.rows[key])
    end
    local requested=(env and field(env,"arch")) or field(name,"arch") or arch
    assert(requested==arch,"requested architecture does not match guest "..arch)
    local key="elf-"..arch
    local id=field(name,key)
    assert(type(id)=="string" and id:match("^elf%-%w%w%w%w%w%w$"),"missing "..key)
    return image(api.where().."/."..id),deps,id
end

local function dispatch(name,key,sponsor,ms,text,program,env)
    assert(hz,"connect a guest first")
    assert(not job,"collect the pending result first")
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
        bytes,external,id=resolve(program,env)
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
    sequence=sequence+1
    local packet=string.pack("<i8i8i8i8i8",sequence,ms,args[1],args[2],#bytes)..bytes
    exchange(send,packet)
    job={s=s,key=key,dependencies=dependencies,target=inputs.version(state,key),
         program=program,external=external,image=id,
         definition=inputs.version(state,def),managed=formula~=nil,
         sponsor=sponsor,grant=hz*ms//1000,ticket=sequence}
    return {ticket=sequence,space=name,output=key,sponsor=sponsor,program=program,image=id,arch=arch}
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
    if inputs.version(state,j.key)~=j.target or inputs.version(state,def)~=j.definition
       or not formulas.matches(state,reads) or reads[j.key] then
        out.status="stale"
    elseif state.room==0 then
        out.status="full"
    else
        write(j.s,j.key,result,state.rows[j.key],nil,reads)
        out.status,out.value="stored",result
        formulas.refresh(j.s)
    end
    return out
end
