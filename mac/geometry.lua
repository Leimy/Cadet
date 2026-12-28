-- A complete pair must fit one 240-byte Station value. Keep the encoding
-- integral from the desktop to Rays.Decode. A double loses low bits.
local G={}
local hues={"ice","brass","lagoon"}
local tint={ice=0,brass=1,lagoon=2}
-- Preview 5's scene, also used to interpret its archived image headers.
G.starter={
    {kind="sphere",x=-1560,y=4750,z=1700,radius=4096,material="brass"},
    {kind="sphere",x=3380,y=2590,z=-1680,radius=2590,material="lagoon"},
    {kind="sphere",x=-3920,y=1610,z=-3380,radius=1610,material="ice"}
}
local function field(n,lo,hi,name)
    assert(math.type(n)=="integer" and n>=lo and n<=hi,
           name.." must be an integer from "..lo.." to "..hi)
    return n
end
function G.pack(b,name)
    assert(b.kind=="sphere",name.." needs :kind :sphere")
    local x=field(b.x,-8192,8191,name.." x")
    local y=field(b.y,0,16383,name.." y")
    local z=field(b.z,-8192,8191,name.." z")
    local r=field(b.radius,1,4096,name.." radius")
    local hue=assert(tint[b.material],name.." needs :material ice, brass or lagoon")
    return ((((x+8192)*16384+y)*16384+z+8192)*4096+r-1)*3+hue
end
local function unpackBall(n)
    field(n,0,3*(1<<54)-1,"sphere code")
    local s=n//3
    local p=s//4096
    return {kind="sphere",x=(p>>28)-8192,y=(p>>14)%16384,z=p%16384-8192,
            radius=s%4096+1,material=hues[1+n%3]}
end
function G.check(panel,name)
    field(panel.light,0,12,name.." light")
    field(panel.camera,7,12,name.." camera")
    field(#panel.objects,0,5,name.." sphere count")
    return panel
end
function G.encode(a,b)
    local v={a.light,a.camera,b.light,b.camera,#a.objects,#b.objects}
    for _,panel in ipairs{a,b} do
        G.check(panel,"Orbit")
        for _,ball in ipairs(panel.objects) do v[#v+1]=G.pack(ball,"sphere") end
    end
    return table.concat(v,"_")
end
function G.decode(scene)
    local v={}
    for s in scene:gmatch("[^_]+") do
        local n=tonumber(s)
        assert(math.type(n)=="integer" and tostring(n)==s,"invalid Orbit field")
        v[#v+1]=n
    end
    assert(table.concat(v,"_")==scene and (#v==4 or #v>=6),"invalid Orbit snapshot")
    local k=6
    local function panel(i)
        local items={}
        if #v==4 then items={table.unpack(G.starter)}
        else
            for j=1,field(v[4+i],0,5,"sphere count") do
                k=k+1
                items[j]=unpackBall(v[k])
            end
        end
        return {light=field(v[2*i-1],0,12,"light"),camera=field(v[2*i],7,12,"camera"),objects=items}
    end
    local a=panel(1)
    local b=panel(2)
    assert(#v==4 or k==#v,"extra Orbit objects")
    return {stage="orbit",parent=a,fork=b}
end
return G
