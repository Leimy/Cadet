-- Synchronous hosted service for the live desktop. The owner delegates
-- immutable objects to one mounted Space. No Space chooses a host command.
local api,open,write,inputs,formulas,save,read,quote,collection=...
local M={}
local directory,service
local output="elf-aarch64"
local fields={"arch","unit","source","interface"}

local function textID(id)
    assert(type(id)=="string" and id:match("^txt%-%w%w%w%w%w%w$"),"expected a text object")
    return id
end

-- Keep arbitrary text out of the single-line journal. Forks and history
-- use the same immutable object mechanism as executable images.
function api.text(name,key,text)
    local s=open(name)
    if text==nil then
        local id=api.get(name,key)
        if not id then return nil end
        if collection then return collection.object(textID(id)) end
        return read(api.where().."/."..textID(id))
    end
    assert(type(text)=="string" and not text:find("%z"),"expected source text")
    if s.state().room==0 then api.compact(name) end
    return api.put(name,key,save(text,true))
end

local function versions(s)
    local state,reads=s.state(),{}
    for _,key in ipairs(fields) do
        assert(not formulas.managed(state,key),"expected ordinary program records")
        inputs.observe(reads,state,key)
    end
    return reads
end
local function current(s,reads)
    local state=s.state()
    for _,key in ipairs(fields) do
        if inputs.version(state,key)~=reads[key] then return false end
    end
    return true
end
local function publish(s,key,id,reads)
    if s.state().room==0 then api.compact(s.name) end
    assert(current(s,reads),"build inputs changed")
    assert(not formulas.managed(s.state(),key),"expected ordinary build output")
    write(s,key,id,s.state().rows[key],nil,reads)
    formulas.refresh(s)
    return id
end

local function send(s,unit,body,spec)
    if s.state().room<3 then api.compact(s.name) end
    api.put(s.name,"unit",unit)
    api.put(s.name,"source",body)
    if spec then api.put(s.name,"interface",spec)
    elseif s.state().rows.interface then api.remove(s.name,"interface") end
end

function M.mount(dir,seed)
    directory=dir
    seed("gnat",{host="macos",language="ada",arch="aarch64",format="elf"})
    service=open("gnat")
    seed(api.namespace("user"),{compiler="gnat"})
end

function M.seed(name,index)
    local s=open(name)
    local state=s.state()
    -- Reopening a desktop must preserve both a compiled revision and
    -- any unbuilt edit. Never recopy the shipping ELF over either one.
    if state.rows[output] or state.removed[output] or state.rows.source or state.removed.source then return end
    local base=directory.."/"..index
    local spec=io.open(base..".ads","rb")
    if spec then spec:close() end
    send(s,read(base..".unit"),save(read(base..".adb"),true),spec and save(read(base..".ads"),true))
    return publish(s,output,save(read(base..".elf")),versions(s))
end

function M.check(name)
    local reads=api.reads(name,output)
    if reads and reads.source then
        assert(current(open(name),reads),"source changed. Run (c.build :"..name..") before starting")
    end
end

-- Read the request back from the service Space. The build uses only
-- these pinned bytes and the fixed display runtime on the Mac.
local function stage(id)
    local name=directory.."/"..textID(id)
    local bytes=collection.object(id)
    local file=assert(io.open(name,"wb"))
    assert(file:write(bytes))
    assert(file:close())
    return name
end
local function compile()
    if service.state().room<3 then api.compact(service.name) end
    local reads=versions(service)
    local job=api.show(service.name)
    local command="./display/live-build.sh --space "..quote(job.unit).." "..quote(directory)
                  .." "..quote(stage(job.source))
    if job.interface then command=command.." "..quote(stage(job.interface)) end
    publish(service,"result","building",reads)
    local pipe=assert(io.popen(command.." 2>&1 >/dev/null","r"))
    local diagnostics=pipe:read(65536)
    local ok=pipe:close()
    if diagnostics then api.text(service.name,"diagnostics",diagnostics)
    elseif job.diagnostics then api.remove(service.name,"diagnostics") end
    if not ok then
        publish(service,"result","failed",reads)
        error((diagnostics or "build failed").."\nSource retained and previous ELF unchanged")
    end
    return publish(service,"result",save(read(directory.."/actor.elf")),reads)
end

function api.build(name,body,spec)
    assert(service,"start ./display/terminal.sh --live")
    local target=api.bindings("user").compiler
    assert(target==service.name,"bind :user :compiler to the hosted :gnat Space")
    local profile=api.show(target)
    assert(profile.host=="macos" and profile.language=="ada" and profile.arch=="aarch64"
           and profile.format=="elf","unsupported compiler profile")
    local s=open(name)
    assert(s~=service,"choose a separate program Space")
    local arch=api.get(name,"arch")
    assert(not arch or arch==profile.arch,"expected an AArch64 program Space")
    assert(not spec or body,"provide the body with the specification")
    if body then
        local unit=type(body)=="string" and body:match("([^/]+)%.adb$")
        assert(unit and unit:match("^[a-z][a-z0-9_]*$"),"expected a lowercase Ada procedure .adb")
        local src,interface=read(body),spec and read(spec)
        send(s,unit,save(src,true),interface and save(interface,true))
    end
    local reads=versions(s)
    local program=api.show(name)
    assert(type(program.unit)=="string" and program.unit:match("^[a-z][a-z0-9_]*$"),
           "set :unit to the lowercase Ada procedure name")
    textID(program.source)
    if program.interface then textID(program.interface) end
    send(service,program.unit,program.source,program.interface)
    return publish(s,output,compile(),reads)
end
return M
