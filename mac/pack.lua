-- Build-time image and first-install volumes. No SQLite on the running host.
local dir="build/vz/"
local live="build/display/live/"
local function read(path)
    local f=assert(io.open(path,"rb"))
    local data=assert(f:read("a"))
    f:close()
    return data
end
local function file(name) return assert(io.open(dir..name,"wb")) end
local function pad(s,n) return s..("\0"):rep(assert(#s<=n and n-#s)) end
local kernel=read(dir.."kernel.img")
local function boot(name,program,mask,actors)
    local init=read(dir..program..".bin")
    assert(#init>0x5f000 and #init<=0x62000)
    local image=file(name..".img")
    local function put(pos,bytes)
        assert(image:seek("set",pos))
        assert(image:write(bytes))
    end
    put(0,pad(kernel,0x20000))
    local size=#actors==3 and 0x1600000 or 0x1200000
    -- Reserve one common RAM extent in the Linux boot header. The two
    -- smaller profiles omit the unused trailing window from the file.
    put(16,string.pack("<I8",0x1600000))
    put(0x20000,string.pack("<I8I8I8I8I8I8I8",3,47,4,0,mask,16,4))
    put(0x21000,init)
    if name=="paired" then put(0x83000,string.pack("<I8",1)) end
    put(size-0x80000-1,"\0")
    for i,actor in ipairs(actors) do
        if actor.entry then
            put(0x83000+(i-1)*10240,pad(read(dir.."sql/"..actor.entry..".elf"),10240))
        end
        local elf=read(actor.path)
        local root=0x40a00000+(i-1)*0x400000
        assert(string.unpack("<I8",elf,25)==root and string.unpack("<I2",elf,55)==56 and string.unpack("<I2",elf,57)==2)
        for j=0,1 do
            local kind,flags,offset,va,pa,size,mem=string.unpack("<I4I4I8I8I8I8I8",elf,65+j*56)
            assert(kind==1 and flags==5+j and va==pa and pa==root+0x200000*j)
            assert((size>0 or (program=="farm" and j==1)) and mem>0 and size<=mem and mem<=0x200000 and offset+size<=#elf)
            put(pa-0x40080000,elf:sub(offset+1,offset+size))
        end
    end
    assert(image:close())
end
if arg[1]=="--web" then
    boot("web","desktop",7,{{path="build/net/web/repl-engine.elf"}})
    return
end
if arg[1]=="--trial" then
    boot("trial","trial",7,{})
    return
end
boot("desktop","desktop",3,{{entry="desktop-entry",path=dir.."sql/desktop-book.elf"},
                            {entry="collection-entry",path=dir.."sql/collection.elf"},
                            {path=dir.."repl-engine.elf"}})
boot("station","desktop",7,{{path=dir.."sql/space.elf"},{path=dir.."sql/book.elf"}})
for _,name in ipairs({"farm","paired"}) do
    boot(name,"farm",7,{{path=dir.."policy.elf"},{path=dir.."sql/projection.elf"}})
end

local sql=assert(io.popen("/usr/bin/sqlite3 -bail :memory:","w"))
sql:write([[PRAGMA page_size=1024;
CREATE TABLE items(name TEXT PRIMARY KEY,rev INTEGER NOT NULL,data BLOB NOT NULL,origin BLOB) WITHOUT ROWID;
PRAGMA user_version=1;
BEGIN;
]])
local function insert(name,data)
    assert(#data>0 and #data<=65536)
    sql:write(("INSERT INTO items VALUES('%s',1,x'%s',NULL);\n"):format(name,
        data:gsub(".",function(c) return ("%02x"):format(c:byte()) end)))
end
local function journal(name,...)
    local s="CadetSpace1 "..name.."\n"
    for i,kv in ipairs({...}) do
        local row=("publish 1 v2 install-%d Create %s"):format(i,kv:gsub(" "," 1 ",1))
        if not row:find("|",1,true) then row=row.."|" end
        s=s..("%08d %03d %s\n"):format(i,#row,row)
    end
    insert(name,s)
end
insert(".elf-Sys000",read(live.."display.elf"))
journal("boot-display","arch aarch64","elf-aarch64 elf-Sys000")
local plan={"display boot-display","clock clock","simulation simulation"}
for i,role in ipairs({"nic","ipv4","udp","application"}) do
    local key="elf-Sys00"..(3+i)
    insert("."..key,read(dir.."client-"..(i==4 and "service" or role)..".elf"))
    journal("boot-"..role,"arch aarch64","elf-aarch64 "..key)
    plan[#plan+1]=role.." boot-"..role
end
journal("desktop-boot",table.unpack(plan))
for i,actor in ipairs({"clock","simulation"}) do
    local program=i==1 and "timepiece" or "drawing"
    local surface=i==1 and "watch" or "lab"
    local unit=i==1 and "timepiece" or "particles"
    insert(".elf-App00"..i,read(live..actor..".elf"))
    insert(".txt-App00"..i,read(live..actor..".source"))
    journal(program,"arch aarch64","unit "..unit,"source txt-App00"..i,
        "elf-aarch64 elf-App00"..i.."|arch=1-1,interface=0-0,source=1-3,unit=1-2")
    journal(surface,"kind draw-v1")
    journal("ns_"..actor,"program "..program,"input "..(i==1 and "local-time" or "gravity"),"surface "..surface)
end
journal("ns_user","work main","ledger ledger_desktop_owner","compiler gnat")
os.remove(dir.."install.db")
sql:write("COMMIT;\nVACUUM INTO 'build/vz/install.db';\n")
assert(sql:close())
local function disk(name,data)
    assert(#data<=524288-512)
    local f=file(name..".raw")
    f:write(pad(string.pack("<I8I8I8",0x3153465654444343,#data,~#data),512),data)
    assert(f:seek("set",1048575))
    f:write("\0")
    assert(f:close())
end
disk("collection",read(dir.."install.db"))
disk("sponsors","")
