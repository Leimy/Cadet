-- A single outstanding request pins an immutable set of version observations.
-- Only the hosted writer can publish a reply, after rechecking the fork.
local api,open,write,value,keyname,label,inputs,formulas=...
local boot,send,receive,stop=connect_guest,send_job,collect_guest,disconnect_guest
connect_guest,send_job,collect_guest,disconnect_guest=nil,nil,nil,nil
local hz,job
local sequence=0
function api.connect(mode)
    assert(not hz,"already connected")
    mode=mode or "hvf"
    local frequency,pid=boot(mode)
    hz=frequency
    return {mode=mode,pid=pid,frequency=hz,cpus=4}
end
function api.disconnect()
    stop()
    hz,job=nil,nil
end
local function exchange(operation,...)
    local ok,result=pcall(operation,...)
    if not ok then api.disconnect(); error(result) end
    return result
end
local keys={"units","rate"}
function api.submit(name,key,sponsor,ms,text)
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
    if formula then
        assert(not text,"omit source to use the saved formula")
        text=formula.source
    end
    assert(type(text)=="string","supply Fennel source or define the formula first")
    local lua=require("fennel")["compile-string"](text,{allowedGlobals={}})
    local bytes=string.dump(assert(load(lua,"=fork","t",{})),true)
    assert(#bytes<=448,"compiled formula exceeds 448 bytes")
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
         definition=inputs.version(state,def),managed=formula~=nil,
         sponsor=sponsor,grant=hz*ms//1000,ticket=sequence}
    return {ticket=sequence,space=name,output=key,sponsor=sponsor}
end

function api.collect()
    local j=assert(job,"no pending result")
    local packet=exchange(receive)
    job=nil
    local ticket,status,result,mask,spent,left=string.unpack("<i8i8i8i8i8i8",packet)
    assert(ticket==j.ticket and spent>=0 and left>=0 and spent+left==j.grant and
           mask>=0 and mask<=3 and status>=0 and status<=2,"invalid guest response")
    local out={ticket=ticket,sponsor=j.sponsor,space=j.s.name,output=j.key,
               spent=spent,returned=left,frequency=hz}
    if status~=0 then
        out.status=status==1 and "exhausted" or "failed"
        return out
    end
    local state=j.s.state()
    local def="_fn-"..j.key
    local reads={}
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
