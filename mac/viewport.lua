-- Fixed-point fractions of the full image. Legacy exports omit the view.
local base="mandelbrot_640_480_32_40_row_ocean62"
local grid=1<<24
return function(layout)
    local a,b,c,d=layout:match("^rays_640_480_32_40_row_orbit62_(%d+)_(%d+)_(%d+)_(%d+)$")
    if a then
        local function field(s,lo)
            local n=tonumber(s)
            assert(n>=lo and n<=12 and tostring(n)==s,"invalid Orbit light or camera")
            return n
        end
        return {stage="orbit",parent={light=field(a,0),camera=field(b,7)},
                fork={light=field(c,0),camera=field(d,7)}}
    end
    local x,y,w=0,0,grid
    if layout~=base then
        x,y,w=layout:match("^"..base.."_(%d+)_(%d+)_(%d+)$")
        x,y,w=tonumber(x),tonumber(y),tonumber(w)
        assert(x and x<=grid and y<=grid and w>=grid//1024 and w<=grid
               and x+w<=grid and y+w<=grid and layout==base.."_"..x.."_"..y.."_"..w,
               "invalid Mandelbrot viewport")
    end
    return {left=x,top=y,span=w,grid=grid}
end
