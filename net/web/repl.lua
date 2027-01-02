-- Boot the upstream Fennel compiler and REPL in the private guest VM.
-- All available Lua modules are embedded. No filesystem searcher.
package = {loaded={}, preload={}, searchers={}, path="", config="/\n;\n?\n!\n-\n"}
function require(name)
    if not package.loaded[name] then
        local load_module = assert(package.preload[name], "no guest module " .. name)
        package.loaded[name] = load_module(name)
    end
    return package.loaded[name]
end
os = {getenv=function() return nil end}
io = {stderr={write=function(_,s) print(s) end}, write=write, flush=function() end}
math = {floor=floor, huge=1/0,
    min=function(a,...) for i=1,select("#",...) do local b=select(i,...); if b<a then a=b end end return a end,
    max=function(a,...) for i=1,select("#",...) do local b=select(i,...); if b>a then a=b end end return a end,
    fmod=function(a,b) return a % b end}
-- INSERT COMPILER
local connect = fennel.eval(site_source, {filename="site.fnl", ["error-pinpoint"]=false})
local site, head, send = connect(exchange, desktop_snapshot ~= nil)
local api = {publish=site.publish}
local env = {c=api, print=print, ipairs=ipairs, next=next, pairs=pairs, select=select,
             assert=assert, error=error, pcall=pcall, xpcall=xpcall, type=type,
             tostring=tostring, tonumber=tonumber, string=string, table=table, math=math,
             getmetatable=getmetatable, setmetatable=setmetatable, rawget=rawget, rawset=rawset,
             rawequal=rawequal, rawlen=rawlen, utf8=utf8, _VERSION=_VERSION}
if desktop_snapshot then
    api.publish = nil
    function api.display()
        local raw = desktop_snapshot()
        local cpus, hz, frames, pos = string.unpack("<I8I8I8", raw)
        local result = {cpus=cpus, frequency=hz, frames=frames, channels={}}
        for i=0,3 do
            local id, ticket, left, core
            id,ticket,left,core,pos = string.unpack("<I8I8I8I8", raw, pos)
            if id ~= 0 then
                table.insert(result.channels, {slot=i, ticket=ticket, cpu=core, ticks=left})
            end
        end
        return result
    end
    function api.help()
        return {"(c.display)", "(c.use)", "(c.show :repl)", "(fn twice [n] (* 2 n))",
                "(c.text :repl :twice)", "(c.fork :repl :lab)", "(c.use :lab)",
                "(c.reads :lab :twice)", "(c.merge :lab [:twice])"}
    end
end
print((desktop_snapshot and "Keel desktop actor" or "Keel guest actor 7") ..
      " / Fennel " .. fennel.version .. " / " .. _VERSION)
local function input(state)
    -- Release the previous turn's compiler trees before parsing the next
    -- expression on the guest's fixed heap.
    if state["stack-size"] == 0 then collectgarbage("collect") end
    return readline(state["stack-size"] == 0 and ">> " or ".. ")
end
local function failure(kind, reason)
    print(kind .. " error: " .. tostring(reason))
end
-- INSERT ENVIRONMENT
fennel.repl{env=env, definition=definition, init=initialize, readChunk=input, onError=failure, ["error-pinpoint"]=false,
            onValues=function(values) print(table.concat(values, "\t")) end}
