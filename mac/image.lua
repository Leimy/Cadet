-- Read-only image projection for the Apple desktop. Only the controller
-- owns the guest request slot. Readers consume complete lines in order.
local id=assert(os.getenv("CADET_IMAGE_ID"))
local path=os.getenv("CADET_LIVE")..".tiles"
local viewport=dofile("mac/viewport.lua")
local header="CadetImage1 "..id.." "
local M={}
function M.snapshot()
    local rows,events={},{}
    local s={name="render",source="station",id=id,access="read",cursor=240,
             cut=240,rows=rows,events=events,completed=0}
    local f <close> = assert(io.open(path,"r"))
    local text=f:read("a")
    local lines=text:gmatch("([^\n]+)\n")
    local first=lines()
    if not first then return s end
    if first=="Stopped" then s.error=first; return s end
    assert(first:sub(1,#header)==header)
    local view=viewport(first:sub(#header+1))
    local function add(key,rev,value)
        s.cursor=rev
        rows[key]=value
        events[#events+1]={key=key,cursor=rev,version=id.."-"..rev,action="Create",value=value}
    end
    add("image",241,{width=640,height=480,tileWidth=32,tileHeight=40,palette=view.stage and "orbit62" or "ocean62",view=view})
    for line in lines do
        local i,r,w,p=line:match("^(%d+) (%d+) (%w+) (%w+)$")
        if not i then s.error=line; break end
        add("tuple-"..(i+1),tonumber(r),{worker=w,revision=tonumber(r),index=tonumber(i),pixels=p})
        s.completed=s.completed+1
    end
    return s
end

function M.follow(network,clock)
    local output=assert(io.open(path,"w"))
    local assemble=dofile("mac/geometry.lua").reader()
    local layout
    local cursor,count,serial=240,0,0
    local pending,expires,blocked
    local seen={}
    local function append(line)
        assert(output:write(line,"\n"))
        assert(output:flush())
    end
    local function page(data)
        assert(data:sub(1,#pending)==pending)
        local lines=data:sub(#pending+1):gmatch("[^;]+")
        local identity,head=lines():match("^(%x+) (%d+)$")
        head=tonumber(head)
        assert(identity==id and head>=cursor)
        for line in lines do
            local r,key,op,value=line:match("^(%d+) ([%w-]+) ([%w-]+) ([%w_-]+)$")
            r=assert(tonumber(r))
            assert(cursor<r and r<=head)
            if not layout then
                layout=assemble(r,key,op,value)
                if layout then
                    viewport(layout)
                    append(header..layout)
                end
            elseif op:match("^ticket%-finish%-") then
                local i,p=value:match("^spixels_i(%d+)_s(%w+)$")
                i=assert(tonumber(i))
                local worker=assert(op:match("%-(%a+%d+)$"))
                local node,lane=worker:match("^(%a+)(%d+)$")
                assert(tonumber(lane)>=1 and ((node=="local" and tonumber(lane)<=8) or (node=="peer" and tonumber(lane)<=32)))
                assert(i<240 and key=="tuple-"..(i+1) and #p==1280 and not seen[i])
                seen[i],count=true,count+1
                append(("%d %d %s %s"):format(i,r,worker,p))
            else
                assert(op:match("^ticket%-take%-") or op:match("^ticket%-move%-"))
            end
            cursor=r
        end
        pending=nil
        return cursor==head and 80 or 0
    end
    local function step()
        local answer
        if pending then
            assert(clock()<expires)
            answer=network(15)
        else
            serial=serial+1
            pending=("CS1 %032x "):format(serial)
            local q=pending.."follow "..id.." "..cursor
            expires=clock()+8000
            answer=network(14,2*65536+#q,nil,nil,nil,nil,q)
        end
        if answer=="submitted" or answer:match("^blocked %d pending") then return 1 end
        if answer:match("^blocked ") then
            blocked=blocked or clock()+8000
            assert(clock()<blocked,"network grant exhausted")
            if answer:match("^blocked 0 ") then pending=nil end
            return 100
        end
        blocked=nil
        local hex=assert(answer:match("^data (%x+)$"))
        return page((hex:gsub("..",function(b) return string.char(tonumber(b,16)) end)))
    end
    return function()
        local ok,delay=pcall(step)
        if ok and count<240 then return clock()+delay end
        if not ok then
            io.stderr:write("Image observer stopped: ",delay,"\n")
            append("Stopped")
        end
        output:close()
        assert(io.open(os.getenv("CADET_LIVE")..".station.done","w")):close()
    end
end
return M
