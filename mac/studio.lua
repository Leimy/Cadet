-- Studio owns a separate collection. Never restore a removed binding on reopen.
local api,bridge,seed,exists,commands=...
local session=assert(os.getenv("CADET_STUDIO"))
bridge.mountCompiler(session,seed)
if not exists("painter") then
    api.painter()
    api.put("painter","unit","scene")
    for key,path in pairs({source="display/scene.adb",interface="display/scene.ads"}) do
        local f=assert(io.open(path))
        api.text("painter",key,f:read("a"))
        f:close()
    end
end
if not exists("sky") then api.surface("sky") end
seed(api.namespace("artist"),{program="painter",surface="sky"})

-- The app ships only the hosted Space operations and the painter profile.
local available={}
for name in ([[
    help station actors services capabilities describe new spaces where info show get put
    remove fork namespace bind bindings resolve fork-actor run reads inputs history
    define fund formula undefine diff merge compact executable text build surface draw
]]):gmatch("%S+") do available[name]=true end
for i=#commands,1,-1 do
    local name=commands[i][1]
    if not available[name] then table.remove(commands,i)
    elseif name=="station" then
        commands[i]={name,"","List local Spaces services and saved actors."}
    elseif name=="describe" then
        commands[i]={name," :artist","Describe a visible name or command."}
    elseif name=="build" then
        commands[i]={name," :variant","Fork :painter, edit :source and build its Scene package on the Mac. First build downloads GNAT."}
    elseif name=="text" then
        commands[i]={name," :painter :source","Read source or interface. Supply a third argument to replace it in a fork."}
    end
end
bridge.available=available
