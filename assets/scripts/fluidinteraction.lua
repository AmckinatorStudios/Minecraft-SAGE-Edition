-- Shape-aware fluid queries used by all actors, without allocating lists per tick.
local W,B=require "world",require "blocks"
local F={}
local WATER=B.byName.water.id
local floor,min,max,sqrt=math.floor,math.min,math.max,math.sqrt
local EPS=1e-8
local fluid
local function model()
    fluid=fluid or require "fluid"
    return fluid
end

-- Eye or projectile point, including the corner-dependent rendered surface.
function F.point(x,y,z)
    local bx,by,bz=floor(x),floor(y),floor(z)
    if W.get(bx,by,bz)~=WATER then return false end
    local top=model().surface(bx,by,bz,x,z)
    return top~=nil and y<top,top
end

-- Intersect the render mesh's two triangles exactly. Their shared
-- diagonal can contain a local maximum inside a clipped footprint edge.
local function at(u,v,a,b,c,d)
    if v>=u then return a+(b-a)*v+(c-b)*u end
    return a+(d-a)*u+(c-d)*v
end
local function footprintTop(x,y,z,ulo,vlo,uhi,vhi)
    if W.get(x,y+1,z)==WATER then return y+1 end
    local m=model()
    local a,b,c,d=m.cornerHeight(x,y,z),m.cornerHeight(x,y,z+1),
                  m.cornerHeight(x+1,y,z+1),m.cornerHeight(x+1,y,z)
    local h=max(at(ulo,vlo,a,b,c,d),at(uhi,vlo,a,b,c,d),
                at(ulo,vhi,a,b,c,d),at(uhi,vhi,a,b,c,d))
    local lo,hi=max(ulo,vlo),min(uhi,vhi)
    if lo<=hi then
        local peak=c>=a and hi or lo
        h=max(h,a+(c-a)*peak)
    end
    return y+h
end

-- Intersect the actor's box with the water volume, not with a flat block
-- height. 'current' is optional for collision/bank probes and HUD queries.
-- Sum wetted cell directions first: currents cancel before normalization.
function F.sample(x0,y0,z0,x1,y1,z1,current)
    if x0>=x1 or y0>=y1 or z0>=z1 then return false,0,0,0,0 end
    local top,vx,vy,vz=nil,0,0,0
    for y=floor(y0),floor(y1-EPS) do
        for z=floor(z0),floor(z1-EPS) do
            for x=floor(x0),floor(x1-EPS) do
                if W.get(x,y,z)==WATER then
                    local h=footprintTop(x,y,z,max(0,x0-x),max(0,z0-z),min(1,x1-x),min(1,z1-z))
                    if h>y0+EPS then
                        top=top and max(top,h) or h
                        if current then
                            local fx,fy,fz=model().flow(x,y,z)
                            vx,vy,vz=vx+fx,vy+fy,vz+fz
                        end
                    end
                end
            end
        end
    end
    local n=sqrt(vx*vx+vy*vy+vz*vz)
    if n>EPS then return true,top,vx/n,vy/n,vz/n end
    return top~=nil,top or 0,0,0,0
end

F.IMPULSE=.014
F.AIR_TICKS=300
function F.airTick(air,submerged,invulnerable)
    if not submerged or invulnerable then return F.AIR_TICKS,false end
    air=(air or F.AIR_TICKS)-1
    if air<=-20 then return 0,true end
    return air,false
end

return F
