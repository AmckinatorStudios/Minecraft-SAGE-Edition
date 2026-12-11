-- Sparse voxel liquids. Block ID and four existing metadata bits are the state.
local W=require "world"
local B=require "blocks"
local F={WATER=11, types={}, maxPerTick=64}
local E,WEST,S,N=1,2,3,4
local DX,DZ={1,-1,0,0},{0,0,1,-1}
local OPP={WEST,E,N,S}
local pack,unpack=require("light").pack,require("light").unpackXYZ
local queue,pending,parked,deferred,origin,indexByChunk
local tick,stats,oldSave

function F.register(id,spec)
    assert(B.drawKind[id]==4 and not F.types[id] and math.type(spec.delay)=="integer" and spec.delay>0)
    F.types[id]=spec
end
F.register(F.WATER,{delay=5,renewable=true})
function F.canDisplace(id)
    local k=B.drawKind[id]
    return id==0 or k==3 or k==5 or k==10 or k==13
end
local function state(x,y,z)
    local v=W.raw(x,y,z)
    if not v then return nil,0 end
    return v&W.ID_MASK,(v>>W.META_SHIFT)&15
end
F.state=state

function F.cornerHeight(x,y,z) return require("fluidmesh").corner(W.raw,x,y,z) end
function F.surface(x,y,z,wx,wz) return y+require("fluidmesh").surface(W.raw,wx,y,wz) end
function F.flow(x,y,z) return require("fluidmesh").flow(W.raw,x,y,z) end

local function region(x,z) return W.ckey(x//16,z//16) end
local function missing(x,z)
    local c=W.chunk(x//16,z//16)
    if not (c and c.generated) then return region(x,z) end
end
local function postpone(k,ck)
    if not ck or parked[k] then return end
    parked[k]=ck
    local set=deferred[ck]
    if not set then set={};deferred[ck]=set end
    set[k]=true
end
local function schedule(x,y,z,dt)
    if not queue or y<0 or y>=W.HEIGHT then return end
    local k=pack(x,y,z)
    local due=tick+dt
    if pending[k] and pending[k]<=due then return end
    pending[k]=due
    if not parked[k] then
        local ck=missing(x,z)
        if ck then postpone(k,ck) else queue.push(k,due) end
    end
end
local function wake(x,y,z)
    local id=state(x,y,z)
    local def=F.types[id]
    if def then schedule(x,y,z,def.delay) end
end
-- Caches depend on the diagonal corner neighbors as well as the adjacent faces.
local function dirtyCorners(x,y,z)
    local cx,cz=x//16,z//16
    local xx=((x&15)==0 and cx-1) or ((x&15)==15 and cx+1)
    local zz=((z&15)==0 and cz-1) or ((z&15)==15 and cz+1)
    if xx and zz then
        W.markSectionDirty(xx,y//16,zz)
        if y%16==0 then W.markSectionDirty(xx,y//16-1,zz) end
    end
    if y%16==0 then
        if xx then W.markSectionDirty(xx,y//16-1,cz) end
        if zz then W.markSectionDirty(cx,y//16-1,zz) end
    end
end
function F.changed(x,y,z,oldId,newId)
    if not queue then return end
    local c=W.chunk(x//16,z//16)
    if not c or c.fluidRestoring or not c.generated then return end
    if F.types[oldId] or F.types[newId] then
        W.markDirty(x,y,z)
        dirtyCorners(x,y,z)
    end
    if origin[pack(x,y,z)] and not F.types[newId] and newId~=0 then
        origin[pack(x,y,z)]=nil
    end
    wake(x,y,z);wake(x,y+1,z);wake(x,y-1,z)
    for d=1,4 do
        local xx,zz=x+DX[d],z+DZ[d]
        if missing(xx,zz) then
            -- Revisit this cell when the neighboring chunk arrives; no forced loading.
            -- Only relevant for changes adjacent to a liquid or a potential opening.
            if F.types[oldId] or F.types[newId] or F.canDisplace(oldId)~=F.canDisplace(newId) then
                schedule(x,y,z,5)
            end
        else wake(xx,y,zz) end
    end
end

local function passable(id,other,level)
    return other and (F.canDisplace(other) or other==id and level~=0)
end
local function nearestDrop(id,x,y,z,step,back)
    local best=999
    for d=1,4 do
        if d~=back then
            local xx,zz=x+DX[d],z+DZ[d]
            local other,level=state(xx,y,zz)
            if passable(id,other,level) then
                local below=state(xx,y-1,zz)
                if y>0 and below and F.canDisplace(below) then return step end
                if step<4 then best=math.min(best,nearestDrop(id,xx,y,zz,step+1,OPP[d])) end
            end
        end
    end
    return best
end
local function route(id,x,y,z,d)
    local xx,zz=x+DX[d],z+DZ[d]
    local other,level=state(xx,y,zz)
    if not passable(id,other,level) then return 1000 end
    if y>0 and F.canDisplace(state(xx,y-1,zz)) then return 0 end
    return nearestDrop(id,xx,y,zz,1,OPP[d])
end
local function editLevel(x,y,z,id,level)
    local raw=W.raw(x,y,z)
    if raw and id~=0 and (raw&W.ID_MASK)==id then
        if ((raw>>W.META_SHIFT)&15)==level then return false end
        if W.setMeta(x,y,z,level) then
            require("chunks").recordEdit(x,y,z,id,level)
            return true
        end
        return false
    end
    local C=require "chunks"
    local ck=region(x,z)
    local idx=(x&15)+(z&15)*16+y*256
    local edits=C.edits[ck]
    local naturalAir=raw and (raw&W.ID_MASK)==0 and (not edits or edits[idx]==nil)
    if id~=0 then
        if not require("interact").floodCell(x,y,z,level,id) then return false end
        if naturalAir and level~=0 then origin[pack(x,y,z)]=true end
    else
        if not require("interact").setBlock(x,y,z,0) then return false end
        local k=pack(x,y,z)
        if origin[k] then
            origin[k]=nil
            edits=C.edits[ck]
            if edits then
                edits[idx]=nil
                if not next(edits) then C.edits[ck]=nil end
            end
        end
    end
    return true
end

local function simulate(k,x,y,z)
    local id,level=state(x,y,z)
    local spec=F.types[id]
    -- Boundary changes can come from an edited air/solid cell, not only water.
    for d=1,4 do
        local ck=missing(x+DX[d],z+DZ[d])
        if ck then postpone(k,ck);return false end
    end
    if not spec then
        for d=1,4 do wake(x+DX[d],y,z+DZ[d]) end
        return true
    end
    local below,belowLevel=state(x,y-1,z)
    if level~=0 then
        local count,min=0,8
        for d=1,4 do
            local other,n=state(x+DX[d],y,z+DZ[d])
            if other==id then
                if n==0 then count=count+1 elseif n>=8 then n=0 end
                min=math.min(min,n)
            end
        end
        local nextLevel=min+1
        if nextLevel>=8 then nextLevel=nil end
        local above,a=state(x,y+1,z)
        if above==id then nextLevel=(a&7)+8 end
        if spec.renewable and count>=2 and (B.solid[below] or below==id and belowLevel==0) then nextLevel=0 end
        if nextLevel==nil then
            editLevel(x,y,z,0,0)
            return true
        elseif nextLevel~=level then
            editLevel(x,y,z,id,nextLevel)
            level=nextLevel
        end
    end
    if y>0 and F.canDisplace(below) then
        editLevel(x,y-1,z,id,(level&7)+8)
    elseif below~=id or level==0 and belowLevel<8 then
        local levelOut=level>=8 and 1 or level+1
        if levelOut<8 then
            local a,b,c,d=route(id,x,y,z,1),route(id,x,y,z,2),route(id,x,y,z,3),route(id,x,y,z,4)
            local best=math.min(a,b,c,d)
            if best<1000 then
                if a==best and F.canDisplace(state(x+1,y,z)) then editLevel(x+1,y,z,id,levelOut) end
                if b==best and F.canDisplace(state(x-1,y,z)) then editLevel(x-1,y,z,id,levelOut) end
                if c==best and F.canDisplace(state(x,y,z+1)) then editLevel(x,y,z+1,id,levelOut) end
                if d==best and F.canDisplace(state(x,y,z-1)) then editLevel(x,y,z-1,id,levelOut) end
            end
        end
    end
    return true
end

function F.step(limit,budgetSeconds)
    if not queue then return end
    tick=tick+1
    if queue.size()==0 then return end
    local clock=Time and Time.clock or os.clock
    local t=clock()
    for _=1,limit or F.maxPerTick do
        local k,due=queue.pop(tick)
        if not k then break end
        local x,y,z=unpack(k)
        local ck=missing(x,z)
        if ck then postpone(k,ck)
        else
            pending[k]=nil
            if simulate(k,x,y,z) then
                stats.processed=stats.processed+1
                stats.maxLate=math.max(stats.maxLate,tick-due)
            else pending[k]=due end
        end
        if budgetSeconds and clock()-t>=budgetSeconds then break end
    end
    local elapsed=clock()-t
    stats.ms=stats.ms+elapsed*1000
    stats.peak=math.max(stats.peak,elapsed*1000)
end
function F.chunkLoaded(c,edits)
    if not queue then return end
    local ck=W.ckey(c.cx,c.cz)
    local list=deferred[ck]
    if list then
        deferred[ck]=nil
        for k in pairs(list) do
            parked[k]=nil
            if pending[k] then queue.push(k,pending[k]) end
        end
    end
    if oldSave and edits and not indexByChunk[ck] then
        indexByChunk[ck]=true
        for idx,v in pairs(edits) do
            local x,y,z=c.cx*16+idx%16,idx//256,c.cz*16+(idx//16)%16
            if F.types[v&W.ID_MASK] or v&W.ID_MASK==0 then F.changed(x,y,z,v&W.ID_MASK,v&W.ID_MASK) end
        end
    end
end
function F.serialize()
    if not queue then return nil end
    local work,sources={},{}
    for k,due in pairs(pending) do work[tostring(k)]=math.max(0,due-tick) end
    for k in pairs(origin) do sources[tostring(k)]=true end
    return {version=1,work=work,transient=sources}
end
local function validKey(v)
    local k=math.tointeger(tonumber(v))
    if not k or k<0 or k>=(1<<(W.version>=3 and 60 or 50)) or (k&255)>=W.HEIGHT then return nil end
    return k
end
function F.reset(saved,migrate)
    assert(tickQueue,"SAGE Craft requires the R23 or newer player (tickQueue)")
    queue,pending,parked,deferred,origin,indexByChunk=tickQueue(),{},{},{},{},{}
    tick,stats,oldSave=0,{processed=0,ms=0,peak=0,maxLate=0},not saved and migrate
    if type(saved)~="table" then return end
    if type(saved.work)=="table" then
        for key,dt in pairs(saved.work) do
            local k=validKey(key)
            if k and type(dt)=="number" and dt>=0 and dt<=1200 and dt%1==0 then
                local x,y,z=unpack(k)
                schedule(x,y,z,math.tointeger(dt))
            end
        end
    end
    if type(saved.transient)=="table" then
        for key,value in pairs(saved.transient) do
            local k=validKey(key)
            if k and value==true then origin[k]=true end
        end
    end
end
function F.stats()
    return stats,queue and queue.size() or 0
end
W.onBlockChanged=F.changed
return F
