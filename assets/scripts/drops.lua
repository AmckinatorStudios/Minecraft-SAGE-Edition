-- ---------------------------------------------------------------------------
-- drops.lua — выпавшие предметы и крошки от сломанного блока.
--
-- Выпавший блок — маленький кубик с гранями из атласа, предмет — плоская
-- картинка из листа иконок. Оба вращаются, падают, лежат на земле и
-- притягиваются к игроку, если в рюкзаке есть место. Одинаковые предметы
-- рядом сливаются в одну стопку — иначе на месте вырубленного леса лежали бы
-- сотни объектов.
-- ---------------------------------------------------------------------------
local W = require "world"
local B = require "blocks"
local A = require "atlas"
local Fi = require "fluidinteraction"

local D = {}

local list = {}
local Resident=require "resident"
local Sh=require "shadows"
local function release(e)
    if e.extra then for _,o in ipairs(e.extra) do DestroyObject(o) end; e.extra=nil end
    if e.obj then DestroyObject(e.obj);e.obj=nil end
    if e.shadow then Sh.destroy(e.shadow);e.shadow=nil end
    e.lastShadow,e.shadowVisible=nil,false
    e.lastSky,e.lastBlock=nil,nil
end
local live=Resident.new(Resident.generated,release)
local activeScratch={}
local serial=0
local renderTime=0

local meshCache = {}
local ICON_MAT = "sagecraft_icon_mat"
local Light = require "lightmap"
local BLOCK_MAT = "assets/materials/entity_block.sagemat"   -- кубик со светом своей клетки

function D.init()
    material(ICON_MAT, {texture = A.ICONS, unlit = true, cutoff = 0.5, double_sided = true, nearest = true})
end

local M = require "mesher"

-- Кубик с центром в нуле: size — сторона; sub — доля плитки (крошки берут
-- кусочек текстуры, а не всю). Развёртка граней — мешера (M.FACES): своя
-- одна на все грани поворачивала и зеркалила текстуру боков (у бревна кольца
-- ложились поперёк коры).
local function cubeMesh(id, size, sub, su, sv)
    if not sub or sub==1 then
        local d=B.byId[id]
        if d and (d.shape or d.draw=="fence" or d.draw=="fence_gate") then
            local a=d.shape and M.shapeItem(id) or M.fenceItem(id)
            local box=d.logSlab and require("blockshape").boxes(require("blockshape").itemMask(d))[1]
            for i=1,#a.position do
                local axis=(i-1)%3+1
                local center=box and (box[axis]+box[axis+3])/2 or .5
                a.position[i]=(a.position[i]-center)*size
            end
            local m=mesh();m.arrays(a);return m
        end
    end
    local tiles = A.itemTiles(id)
    -- Коробка предмета (люк — плита посередине по высоте); без неё — куб.
    local def=B.byId[id]
    local box=def and (def.itemBox or def.draw=="snow_layer" and require("snowblock").box(0)) or {0,0,0,1,1,1}
    local pos, nrm, uv, uv2, idx = {}, {}, {}, {}, {}
    local nv = 0
    for fi, f in ipairs(M.FACES) do
        local tu, tv, ts = A.tileOrigin(tiles[f.tile])
        for k = 1, 4 do
            local c = f.c[k]
            local p = {}
            for a = 1, 3 do p[a] = box[a] + c[a] * (box[a + 3] - box[a]) end
            for a = 1, 3 do pos[#pos + 1] = (p[a] - 0.5) * size end
            for a = 1, 3 do nrm[#nrm + 1] = f.n[a] end
            local qu, qv = M.faceUV(fi, p)
            local q = {qu, qv}
            uv[#uv + 1] = tu + (su + q[1] * sub) * ts
            uv[#uv + 1] = tv + (sv + q[2] * sub) * ts
            uv2[#uv2 + 1] = 15; uv2[#uv2 + 1] = 0
        end
        for _, i in ipairs({1, 2, 3, 1, 3, 4}) do idx[#idx + 1] = nv + i end
        nv = nv + 4
    end
    local m = mesh()
    m.arrays{position = pos, normal = nrm, uv = uv, uv2 = uv2, index = idx}
    return m
end

local function iconMesh(id, size)
    local x, y, w, h = A.iconRect(id)
    local W_, H_ = A.ICON * A.ICON_COLS, A.iconSheetHeight
    -- Прямоугольник иконки считается от верха листа, UV — от низа.
    local u0, u1 = x / W_, (x + w) / W_
    local v1 = 1 - y / H_
    local v0 = 1 - (y + h) / H_
    local s = size / 2
    local m = mesh()
    m.arrays{
        position = {-s, -s, 0,  s, -s, 0,  s, s, 0,  -s, s, 0},
        normal = {0, 0, 1, 0, 0, 1, 0, 0, 1, 0, 0, 1},
        uv = {u0, v0, u1, v0, u1, v1, u0, v1},
        index = {1, 2, 3, 1, 3, 4},
    }
    return m
end

D.cubeMesh = function(id, size) return cubeMesh(id, size, 1, 0, 0) end
D.iconMesh = iconMesh

-- Объёмный предмет: его иконка, выдавленная в толщину 1/16 предмета — как у
-- Minecraft (пиксель картинки 16×16). Набор текстур 32×32, иконка — 64, так
-- что толщина — 4 пикселя иконки; в пикселях она считается от размера иконки,
-- а не задана числом, чтобы не зависеть от разрешения набора. Торцы — цветом
-- своих пикселей. Свет — полный (uv2 = 15): яркость задаёт день и сторона.
local DEPTH = math.max(1, A.ICON // 16)
local extruded = {}
function D.itemMesh(id, size)
    local key = id .. ":" .. size
    if extruded[key] then return extruded[key] end
    local x, y, w, h = A.iconRect(id)
    local m = extrude(A.iconCanvas, {x = x, y = y, w = w, h = h, depth = DEPTH, cutoff = 0.1})
    for i = 1, m.vertices do m.set_uv2(i, 15, 0) end
    m.scale(size)
    if A.iconsReady then extruded[key] = m end
    return m
end
D.ITEM_MAT = "assets/materials/item.sagemat"

local function isCube(id)
    local d = B.byId[id]
    return d and d.isBlock and d.draw ~= "cross" and d.draw ~= "torch" and d.draw ~= "ladder" and d.draw ~= "pane"
end

local function applyCube(o, id)
    local key = A.festiveIcon(id) and id + 1024 or id
    meshCache[key] = meshCache[key] or cubeMesh(id, 0.25, 1, 0, 0)
    meshCache[key].apply(o)
    SetMaterial(o, BLOCK_MAT)
end

local function spawnObject(id)
    local o = SpawnObject("Drop " .. id)
    if isCube(id) then
        applyCube(o, id)
    else
        if require("menu").options.fancy and A.iconsReady then
            D.itemMesh(id, .5).apply(o)
        else
            iconMesh(id,.5).apply(o)
        end
        SetMaterial(o, D.ITEM_MAT)
    end
    return o
end

local Bounds = require "bounds"
local TICK, HALF = 0.05, 0.125
local acc,clock=0,0
local flights={}
local function randomSigned() return math.random()-math.random() end
local axisKeys={"x","y","z"}
local ICE=B.byName.ice.id
local LAVA=B.byName.lava and B.byName.lava.id
local function setPrevious(e) e.px,e.py,e.pz=e.x,e.y,e.z end
function D.spawn(id, n, x, y, z, vx, vy, vz, wear)
    if not B.byId[id] or n<=0 then return end
    local e={id=id,n=n,wear=wear,x=x,y=y,z=z,vx=vx or (math.random()-.5)*4,
        vy=vy or 4,vz=vz or (math.random()-.5)*4,ticks=0,delay=10,phase=math.random()*2*math.pi}
    setPrevious(e)
    serial=serial+1
    e.index,e.serial=#list+1,serial
    list[e.index]=e
    live:set(e,x,z,e)
    return e
end
function D.spawnAtPlayer(id,n,wear)
    local P=require "player"
    local x,y,z=P.eye()
    return D.spawn(id,n,x,y-.3,z,0,2,0,wear)
end
function D.throwVelocity(dx,dy,dz,rng)
    rng=rng or math.random
    local a,spread=rng()*2*math.pi,rng()*.02
    -- Sage forward is -Z, and positive pitch looks up.
    return (dx*.3+math.cos(a)*spread)*20,(dy*.3+.1+(rng()-rng())*.1)*20,(dz*.3+math.sin(a)*spread)*20
end
function D.throwFromPlayer(id,n,wear)
    if require("coop").guest() then
        require("coop").command("inventory",{action="dropHeld",one=n==1});return
    end
    local P=require "player"
    local x,y,z=P.eye()
    local vx,vy,vz=D.throwVelocity(P.lookDir())
    local e=D.spawn(id,n,x,y-.3,z,vx,vy,vz,wear)
    if e then e.delay=40 end
    return e
end

-- Sweep the entire displacement in each axis against the same voxel boxes
-- used for players. The item position is the centre of a 0.25^3 box.
local skin=1e-8
local mins,maxs={},{}
local function move(e,axis,d)
    if d==0 then return 0 end
    local key=axisKeys[axis]
    local x,y,z=e.x,e.y,e.z
    mins[1],mins[2],mins[3]=x-HALF,y-HALF,z-HALF
    maxs[1],maxs[2],maxs[3]=x+HALF,y+HALF,z+HALF
    local function first(a) return math.floor(mins[a]+(a==axis and math.min(d,0) or 0)+skin) end
    local function last(a) return math.floor(maxs[a]+(a==axis and math.max(d,0) or 0)-skin) end
    local u,v=axis%3+1,(axis+1)%3+1
    for bx=first(1),last(1) do for by=first(2)-1,last(2) do for bz=first(3),last(3) do
        local id=W.get(bx,by,bz)
        if B.solid[id] then
            local ox=axis==1 and bx or axis==2 and by or bz
            local ou=u==1 and bx or u==2 and by or bz
            local ov=v==1 and bx or v==2 and by or bz
            local boxes=Bounds.collision(id,W.meta(bx,by,bz),bx,by,bz)
            for _,b in ipairs(boxes) do
                if maxs[u]>ou+b[u]+skin and mins[u]<ou+b[u+3]-skin
                    and maxs[v]>ov+b[v]+skin and mins[v]<ov+b[v+3]-skin then
                    local lo,hi=ox+b[axis],ox+b[axis+3]
                    if d>0 and maxs[axis]<=lo+skin then d=math.min(d,math.max(0,lo-maxs[axis]))
                    elseif d<0 and mins[axis]>=hi-skin then d=math.max(d,math.min(0,hi-mins[axis])) end
                end
            end
        end
    end end end
    e[key]=e[key]+d
    return d
end
function D.physicsTick(e)
    setPrevious(e)
    local x,y,z=e.x,e.y,e.z
    local wet,_,wx,wy,wz=Fi.sample(x-HALF,y-HALF,z-HALF,x+HALF,y+HALF,z+HALF,true)
    if wet then
        local impulse=Fi.IMPULSE*20
        e.vx,e.vy,e.vz=e.vx+wx*impulse,e.vy+wy*impulse,e.vz+wz*impulse
    end
    e.vy=e.vy-.8
    local wantY=e.vy*TICK
    local movedY=move(e,2,wantY)
    local ground=wantY<0 and movedY>wantY+skin
    if wantY>0 and movedY<wantY-skin then e.vy=0 end
    local wantX,wantZ=e.vx*TICK,e.vz*TICK
    if math.abs(move(e,1,wantX)-wantX)>skin then e.vx=0 end
    if math.abs(move(e,3,wantZ)-wantZ)>skin then e.vz=0 end
    local friction=.98
    if ground then
        local under=W.get(math.floor(e.x),math.floor(e.y-HALF-.005),math.floor(e.z))
        friction=friction*(under==ICE and .98 or .6)
    end
    if LAVA and W.get(math.floor(e.x),math.floor(e.y),math.floor(e.z))==LAVA then
        if not e.hot or e.ticks%25==0 then e.vx,e.vy,e.vz=randomSigned()*4,4,randomSigned()*4 end
        e.hot=true
        e.lavaTicks=(e.lavaTicks or 0)+1
    else e.hot,e.lavaTicks=false,0 end
    e.vx,e.vy,e.vz=e.vx*friction,e.vy*.98,e.vz*friction
    if ground then e.vy=-e.vy*.5 end
    e.ground=ground
end
function D.canPickup(e,P)
    local p=P.pos
    local half=(P.WIDTH or .6)/2+1+HALF
    return e.delay<=0 and math.abs(e.x-p.x)<half and math.abs(e.z-p.z)<half
        and e.y+HALF>p.y-.5 and e.y-HALF<p.y+(P.HEIGHT or 1.8)+.5
end
function D.stackCopies(n) return n>40 and 5 or n>20 and 4 or n>5 and 3 or n>1 and 2 or 1 end
function D.motion(age,phase)
    return math.sin(age/10+phase)*.1+.1,(age/20+phase)*180/math.pi
end
function D.pickupT(age) return math.min(1,math.max(0,age/3))^2 end

function D.serialize()
    local out={}
    for _,e in ipairs(list) do
        out[#out+1]={id=e.id,n=e.n,wear=e.wear,x=e.x,y=e.y,z=e.z,
            vx=e.vx,vy=e.vy,vz=e.vz,age=e.ticks/20,ticks=e.ticks,delay=e.delay,phase=e.phase}
    end
    return out
end
local function remove(e)
    if not e.index then return end
    live:erase(e)
    local i,last=e.index,list[#list]
    list[#list]=nil
    if last~=e then list[i],last.index=last,i end
    e.index=nil
end
function D.clear()
    live:clear()
    for _,f in ipairs(flights) do if f.obj then DestroyObject(f.obj) end end
    list,activeScratch,flights={},{},{}
    clock,acc,renderTime=0,0,0
end
function D.load(saved)
    D.clear()
    if type(saved)~="table" then return end
    for _,e in ipairs(saved) do
        if type(e)=="table" and B.byId[e.id] and not B.mixed[e.id]
            and math.type(e.n)=="integer" and e.n>0 and e.n<=B.maxStack(e.id)
            and type(e.x)=="number" and type(e.y)=="number" and type(e.z)=="number"
            and math.abs(e.x)<3e7 and math.abs(e.z)<3e7 and e.y>=-10 and e.y<2048 then
            local age=type(e.age)=="number" and math.max(-1.2,e.age) or 0
            local ticks=math.type(e.ticks)=="integer" and e.ticks or math.floor(math.max(0,age)*20)
            if ticks<6000 then
                local function speed(v) return type(v)=="number" and math.max(-40,math.min(40,v)) or 0 end
                local q=D.spawn(e.id,e.n,e.x,e.y,e.z,speed(e.vx),speed(e.vy),speed(e.vz),e.wear)
                q.ticks=math.max(0,ticks)
                q.delay=math.type(e.delay)=="integer" and math.min(40,math.max(0,e.delay)) or math.ceil(math.max(0,.6-age)*20)
                if type(e.phase)=="number" and math.abs(e.phase)<=2*math.pi then q.phase=e.phase end
            end
        end
    end
end

local function tryMerge(e)
    local best
    for bx=math.floor(e.x-.75)//16,math.floor(e.x+.75)//16 do
        for bz=math.floor(e.z-.75)//16,math.floor(e.z+.75)//16 do
            local bucket=live.buckets[W.ckey(bx,bz)]
            if bucket then for o in pairs(bucket) do
                if o~=e and live.active[o] and o.id==e.id and o.wear==e.wear
                    and o.n+e.n<=B.maxStack(e.id) and math.abs(o.y-e.y)<.25
                    and math.abs(o.x-e.x)<.75 and math.abs(o.z-e.z)<.75
                    and (not best or o.serial<best.serial) then best=o end
            end end
        end
    end
    if best then
        local keep,lose=e,best
        if best.n>e.n or best.n==e.n and best.serial<e.serial then keep,lose=best,e end
        keep.n=keep.n+lose.n
        keep.delay=math.max(keep.delay,lose.delay)
        keep.ticks=math.min(keep.ticks,lose.ticks)
        remove(lose)
    end
end
local function take(e,P,Inv)
    local n=e.n
    local left=Inv.add(e.id,n,e.wear)
    if left>=n then return end
    require("interact").stats.picked=require("interact").stats.picked+n-left
    require("sounds").pop(P.pos.x,P.pos.y+.9,P.pos.z)
    if #flights<32 then
        local bob,rot=D.motion(e.ticks,e.phase)
        local obj=left==0 and e.obj or nil
        if obj then e.obj=nil end
        flights[#flights+1]={id=e.id,x=e.x,y=e.y+bob,z=e.z,rot=rot,start=clock,obj=obj}
    end
    e.n=left
    if left==0 then remove(e) end
end

function D.tick(P,Inv)
    clock=clock+1
    local n=0
    for _,e in pairs(live.active) do n=n+1;activeScratch[n]=e end
    table.sort(activeScratch,function(a,b) return a.serial<b.serial end)
    for i=1,n do
        local e=activeScratch[i];activeScratch[i]=nil
        if e.index and live.active[e] then
            if e.delay>0 then e.delay=e.delay-1 end
            e.ticks=e.ticks+1
            D.physicsTick(e)
            if e.ticks>=6000 or e.y< -10 or e.lavaTicks>=20 then remove(e)
            else
                live:set(e,e.x,e.z,e)
                if live.active[e] and (e.ticks%25==1 or math.floor(e.x)~=math.floor(e.px)
                        or math.floor(e.y)~=math.floor(e.py) or math.floor(e.z)~=math.floor(e.pz))
                        and B.maxStack(e.id)>1 then tryMerge(e) end
                if e.index and live.active[e] and D.canPickup(e,P) then take(e,P,Inv) end
                if e.index then require("coopgame").pickup(e,take) end
            end
        end
    end
end

function D.update(dt)
    local P,Inv=require "player",require "inventory"
    acc=acc+math.min(dt,.25)
    while not require("coop").guest() and acc+1e-9>=TICK do D.tick(P,Inv);acc=math.max(0,acc-TICK) end
    local partial=require("coop").guest() and math.min(1,acc/.1) or acc/TICK
    local cx,cy,cz=Sh.camera()
    renderTime=renderTime+dt
    for _,e in pairs(live.active) do
        local festive=A.festiveIcon(e.id)
        local mode=require("menu").options.fancy and A.iconsReady or false
        if e.obj and not isCube(e.id) and e.mode~=mode then release(e) end
        if not e.obj then e.obj=spawnObject(e.id);e.festive,e.mode=festive,mode
        elseif e.id==B.byName.chest.id and festive~=e.festive then applyCube(e.obj,e.id);e.festive=festive end
        local x=e.px+(e.x-e.px)*partial
        local y=e.py+(e.y-e.py)*partial
        local z=e.pz+(e.z-e.pz)*partial
        local bob,rot=D.motion(e.ticks+partial,e.phase)
        if not mode and not isCube(e.id) then rot=math.deg(math.atan(cx-x,cz-z)) end
        e.obj.Transform.Position=Vec3(x,y+bob,z)
        e.obj.Transform.Rotation=Vec3(0,rot,0)
        local dist=(x-cx)^2+(y-cy)^2+(z-cz)^2
        local copies=dist<144 and D.stackCopies(e.n) or 1
        if copies>1 and not e.extra then e.extra={} end
        if e.extra then
            for i=#e.extra,copies,-1 do DestroyObject(e.extra[i]);e.extra[i]=nil end
            for i=1,copies-1 do
                local o=e.extra[i]
                if not o then o=spawnObject(e.id);e.extra[i]=o end
                local a=e.phase+i*2.39996323
                local spread=isCube(e.id) and .07 or .025*i
                o.Transform.Position=Vec3(x+math.cos(a)*spread,y+bob+i*.016,z+math.sin(a)*spread)
                o.Transform.Rotation=Vec3(0,rot,0)
            end
        end
        local sl,bl=Light.levels(x,y+.165,z)
        if sl~=e.lastSky or bl~=e.lastBlock then
            Light.applyLevels(e.obj,sl,bl)
            e.lastSky,e.lastBlock=sl,bl
        end
        if e.extra then for _,o in ipairs(e.extra) do Light.applyLevels(o,sl,bl) end end
        if Sh.fancy and dist<256 then
            if not e.shadow then e.shadow=Sh.new("Drop Shadow") end
            local fast=dist<64 and 30 or 15
            local phase=math.floor(renderTime*fast+(e.serial*.6180339)%1)
            if not e.shadowVisible or e.lastShadow~=phase then
                e.lastShadow,e.shadowVisible=phase,true
                Sh.place(e.shadow,x,y-HALF,z,.15,.75,cx,cy,cz)
            end
        elseif e.shadowVisible then Sh.hide(e.shadow);e.shadowVisible=false end
    end
    for i=#flights,1,-1 do
        local f=flights[i]
        local age=clock-f.start+partial
        if age>=3 then
            if f.obj then DestroyObject(f.obj) end
            flights[i]=flights[#flights];flights[#flights]=nil
        else
            if not f.obj then f.obj=spawnObject(f.id) end
            local x,y,z=P.viewEye()
            local t=D.pickupT(age)
            f.obj.Transform.Position=Vec3(f.x+(x-f.x)*t,f.y+(y-.5-f.y)*t,f.z+(z-f.z)*t)
            f.obj.Transform.Rotation=Vec3(0,f.rot,0)
            local a,b=Light.levels(x,y,z);Light.applyLevels(f.obj,a,b)
        end
    end
end
function D.count() return #list end
function D.activeCount()
    local n=0
    for _ in pairs(live.active) do n=n+1 end
    return n
end
function D.remove(e) if e.index then remove(e) end end

function D.netState()
    local out={}
    for _,e in ipairs(list) do
        if live.active[e] then
            if #out>=256 then break end
            out[#out+1]={netid=e.serial,id=e.id,n=e.n,wear=e.wear,x=e.x,y=e.y,z=e.z,ticks=e.ticks,phase=e.phase}
        end
    end
    return out
end
function D.netSync(states,keep)
    local byId,seen={},{}
    for _,e in ipairs(list) do if e.networkId then byId[e.networkId]=e end end
    for _,d in ipairs(states) do
        local e=byId[d.netid]
        if not e then e=D.spawn(d.id,d.n,d.x,d.y,d.z,0,0,0,d.wear);e.networkId=d.netid end
        setPrevious(e)
        e.x,e.y,e.z,e.n,e.ticks=d.x,d.y,d.z,d.n,d.ticks
        e.phase=d.phase;seen[e]=true;live:set(e,e.x,e.z,e)
    end
    for i=#list,1,-1 do if not keep and not seen[list[i]] then remove(list[i]) end end
    acc=0
end
function D.netRemove(id)
    -- Preserve live objects without reapplying serialized fields.
    local target
    for _,e in ipairs(list) do if e.networkId==id then target=e;break end end
    if not target then return end
    remove(target)
end
return D

