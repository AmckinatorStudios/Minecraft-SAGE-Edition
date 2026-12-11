-- Both halves share a block ID; bit 3 identifies the upper cell.
local W,B=require "world",require "blocks"
local D={ID=215,UPPER=8}
local GRASS,DIRT,FARMLAND=B.byName.grass.id,B.byName.dirt.id,B.byName.farmland.id
local SHORT=B.byName.tallgrass.id
function D.soil(id) return id==GRASS or id==DIRT or id==FARMLAND end
local function lower(x,y,z) return W.get(x,y,z)==D.ID and W.meta(x,y,z)&D.UPPER==0 end
local function upper(x,y,z) return W.get(x,y,z)==D.ID and W.meta(x,y,z)&D.UPPER~=0 end
local function empty(id) return id==0 or id==SHORT end
function D.place(x,y,z,set)
    if y<=0 or y+1>=W.HEIGHT or not D.soil(W.get(x,y-1,z))
        or not empty(W.get(x,y,z)) or not empty(W.get(x,y+1,z)) then return false end
    local was=W.get(x,y,z)
    if not set(x,y,z,D.ID,0) then return false end
    if set(x,y+1,z,D.ID,D.UPPER) then return true end
    set(x,y,z,was,0)
    return false
end
function D.changed(x,y,z,was,oldMeta,id,meta,set,onSupportLoss)
    if was==D.ID and (id~=D.ID or (oldMeta&8)~=(meta&8)) then
        local top=(oldMeta&8)~=0
        local mate=y+(top and -1 or 1)
        if (top and lower(x,mate,z)) or (not top and upper(x,mate,z)) then
            set(x,mate,z,0,0)
        end
    end
    if was~=id and lower(x,y+1,z) and not D.soil(id) then
        if set(x,y+1,z,0,0) and onSupportLoss then onSupportLoss(x,y+1,z) end
    end
end
-- Used only after the complete edit list is restored. No particles or drops
-- on reload, and no scanning of ordinary columns or untampered terrain.
function D.repair(x,y,z,set)
    if W.get(x,y,z)~=D.ID then return false end
    local top=upper(x,y,z)
    local supportY=y-(top and 2 or 1)
    local hasPartner=top and lower(x,y-1,z) or not top and upper(x,y+1,z)
    if hasPartner and D.soil(W.get(x,supportY,z)) then return false end
    return set(x,y,z,0,0)==true
end
return D
