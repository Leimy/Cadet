-- Fixed-point fractions of the full image. Legacy exports omit the view.
local geometry=dofile("mac/geometry.lua")
local base="mandelbrot_640_480_32_40_row_ocean62"
local grid=1<<24
return function(layout)
    local scene=layout:match("^rays_640_480_32_40_row_orbit62_(.*)$")
    if scene then return geometry.decode(scene) end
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
