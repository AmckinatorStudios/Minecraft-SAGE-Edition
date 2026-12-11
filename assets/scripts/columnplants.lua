
local W,B = require "world",require "blocks"
local T={}
local CACTUS,REED=B.byName.cactus.id,B.byName.reeds.id
local SAND,DIRT,GRASS=B.byName.sand.id,B.byName.dirt.id,B.byName.grass.id
local sides={{1,0},{-1,0},{0,1},{0,-1}}
function T.is(id) return id==CACTUS or id==REED end

-- allowUnknown is for a neighbor update at an unloaded chunk edge only.
function T.supports(id,x,y,z,allowUnknown)
    local below=W.get(x,y-1,z)
    if id==CACTUS then
        if below~=SAND and below~=CACTUS then return false end
        for _,s in ipairs(sides) do
            if B.solid[W.get(x+s[1],y,z+s[2])] then return false end
        end
        return B.drawKind[W.get(x,y+1,z)]~=4
    elseif id==REED then
        if below==REED then return true end
        if below~=SAND and below~=DIRT and below~=GRASS then return false end
        local unknown=false
        for _,s in ipairs(sides) do
            local raw=W.raw(x+s[1],y-1,z+s[2])
            if not raw then unknown=true
            elseif B.drawKind[raw&1023]==4 then return true end
        end
        return allowUnknown and unknown
    end
    return false
end

local checking=false
function T.onSet(x,y,z)
    if checking then return end
    checking=true
    local function validate(px,py,pz)
        local id=W.get(px,py,pz)
        if not T.is(id) or T.supports(id,px,py,pz,true) then return end
        local top=py
        while W.get(px,top+1,pz)==id do top=top+1 end
        local act=require "interact"
        local drops=require "drops"
        for yy=top,py,-1 do
            if act.setBlock(px,yy,pz,0) then drops.spawn(id,1,px+.5,yy+.4,pz+.5,0,1,0) end
        end
    end
    validate(x,y,z)
    validate(x,y+1,z)
    for _,s in ipairs(sides) do
        validate(x+s[1],y,z+s[2])
        validate(x+s[1],y+1,z+s[2])
    end
    checking=false
end

function T.randomTick(id,x,y,z)
    if y+1>=W.HEIGHT or W.get(x,y+1,z)~=0 then return end
    if not T.supports(id,x,y,z,false) or not T.supports(id,x,y+1,z,false) then return end
    if W.get(x,y-1,z)==id and W.get(x,y-2,z)==id then return end
    local a=require "interact"
    local age=W.meta(x,y,z)
    if age==15 then
        if a.setBlock(x,y+1,z,id,0) then
            W.setMeta(x,y,z,0)
            require("chunks").recordEdit(x,y,z,id,0)
        end
    else
        W.setMeta(x,y,z,age+1)
        require("chunks").recordEdit(x,y,z,id,age+1)
    end
end

function T.touchingCactus(x,y,z,width,height)
    local e=0.002
    local r=width/2+e
    for by=math.floor(y-1-e),math.floor(y+height+e) do
        for bz=math.floor(z-r),math.floor(z+r) do for bx=math.floor(x-r),math.floor(x+r) do
            if W.get(bx,by,bz)==CACTUS and require("bounds").overlaps(CACTUS,0,bx,by,bz,
                x-r,y-e,z-r,x+r,y+height+e,z+r) then return true end
        end end
    end
    return false
end
return T

