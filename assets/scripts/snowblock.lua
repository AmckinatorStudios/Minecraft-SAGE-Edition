local W, B = require "world", require "blocks"
local S = {ID=B.byName.snow_layer.id, ICE=B.byName.ice.id, WATER=B.byName.water.id, NATURAL=8}
local selection, collision = {}, {}
for n=0,7 do
    selection[n]={0,0,0,1,(n+1)/8,1}
    collision[n]=n==0 and {} or {{0,0,0,1,n/8,1}}
end
function S.box(meta) return selection[(meta or 0)&7] end
function S.collision(meta) return collision[(meta or 0)&7] end

function S.supported(x,y,z)
    if y<=0 or y>=W.HEIGHT then return false end
    local below=W.get(x,y-1,z)
    if below==S.ICE then return false end
    if below==S.ID then return W.meta(x,y-1,z)&7==7 end
    if B.isLeaves[below] or B.opaque[below] and B.solid[below] then return true end
    if B.doubleShape[below] then
        local b=B.byId[below]
        local meta=W.meta(x,y-1,z)
        return meta&8~=0 or b.shape=="slab" and meta&1~=0
    end
    return B.mixed[below] and W.meta(x,y-1,z)&3==0 or false
end

function S.plan(t)
    local x,y,z=t.x,t.y,t.z
    if t.id ~= S.ID or t.ny ~= 1 then x,y,z=x+t.nx,y+t.ny,z+t.nz end
    local current=W.get(x,y,z)
    local level=0
    if current==S.ID then
        level=(W.meta(x,y,z)&7)+1
        if level>7 then
            if t.id~=S.ID or t.ny~=1 or x~=t.x or y~=t.y or z~=t.z then return end
            y,level=y+1,0
            current=W.get(x,y,z)
            if current==S.ID then return end
        end
    end
    if current~=0 and current~=S.ID and current~=B.byName.tallgrass.id then return end
    if S.supported(x,y,z) then return x,y,z,level end
end

function S.canReplace(id,meta)
    return id==S.ID and (meta&7)<7
end
function S.harvest(meta) return 1+((meta or 0)&7) end
function S.isNatural(id,meta) return (id==S.ID or id==S.ICE) and meta&S.NATURAL~=0 end
return S
