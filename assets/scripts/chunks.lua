-- ---------------------------------------------------------------------------
-- chunks.lua — какие участки есть в мире и какие секции видны.
--
-- Участок проходит три ступени: СГЕНЕРИРОВАН -> ОСВЕЩЁН -> ПОСТРОЕН (меши
-- секций). Свет участка ставится, только когда сгенерированы все соседи
-- (свет течёт через края), меш — когда освещены все соседи (сглаженный свет
-- и затенение углов читают клетку соседа). Поэтому вокруг видимого мира
-- всегда есть кольцо «сгенерированных, но не нарисованных» участков.
--
-- Работа делится по кадрам бюджетом в миллисекундах: ближние участки первыми,
-- чтобы под ногами мир появлялся раньше горизонта.
-- ---------------------------------------------------------------------------
local W = require "world"
local G = require "gen"
local B = require "blocks"
local L = require "light"
local M = require "mesher"
local Resident=require "resident"

local C = {}

function C.clampRadius(radius)
    local n = tonumber(radius)
    if not n or n ~= n then return 6 end
    return math.floor(math.max(2, math.min(16, n)) + 0.5)
end

C.radius = 6                 -- участков вокруг игрока (видимость)
C.budgetMs = 2.5               -- миллисекунд на кадр для генерации и мешей
C.objects = {}               -- [ключ секции] = {solid=объект, liquid=объект}
C.stats = {gen = 0, light = 0, mesh = 0}   -- секунды по ступеням (отладка, F3)
C.edits = {}                 -- [ключ участка] = {[индекс клетки] = id} — что поменял игрок

local MAT_SOLID = "assets/materials/chunk.sagemat"
local MAT_LIQUID = "assets/materials/water.sagemat"

local function now() return Time.clock() end

local function neighborsReady(cx, cz, field)
    for dx = -1, 1 do
        for dz = -1, 1 do
            local c = W.chunk(cx + dx, cz + dz)
            if not c or not c[field] then return false end
        end
    end
    return true
end

-- The provenance bit lives in normal saved metadata. Only touched columns
-- carry entries; ordinary/generated snow and ice never enter this index.
local function markSeasonal(c,x,y,z,id,meta)
    local column=(x&15)+16*(z&15)
    local natural=(id==77 or id==29) and (meta or 0)&8~=0
    if natural then
        c.seasonal=c.seasonal or {}
        local ys=c.seasonal[column] or {}
        c.seasonal[column],ys[y]=ys,true
    else
        local ys=c.seasonal and c.seasonal[column]
        if ys then
            ys[y]=nil
            if not next(ys) then c.seasonal[column]=nil end
        end
    end
end

local function applyEdits(c)
    local e = C.edits[W.ckey(c.cx, c.cz)]
    if not e then return end
    c.fluidRestoring=true
    local snowLevels, plantChecks
    local double=B.byName.double_grass.id
    for idx, v in pairs(e) do
        local lx, lz, y = idx % 16, (idx // 16) % 16, idx // 256
        local x, z = c.cx * 16 + lx, c.cz * 16 + lz
        -- Правка = номер блока + метаданные × 1024 (ориентация факела).
        local id = v & 0x3FF
        if id==double or W.get(x,y,z)==double or W.get(x,y-1,z)==double or W.get(x,y+1,z)==double then
            plantChecks=plantChecks or {}
            for dy=-2,2 do
                if y+dy>=0 and y+dy<W.HEIGHT then plantChecks[idx+dy*256]=true end
            end
        end
        W.setId(x, y, z, id)
        require("crops").trackRestored(x,y,z,id)
        if v >= 1024 then W.setMeta(x, y, z, v >> 10) end
        markSeasonal(c,x,y,z,id,v>>10)
        if id==77 then snowLevels=snowLevels or {};snowLevels[#snowLevels+1]=idx end
    end
    if snowLevels then
        local S=require "snowblock"
        table.sort(snowLevels) -- settle lower layers before looking at their tops
        for _,idx in ipairs(snowLevels) do
            local x,y,z=c.cx*16+idx%16,idx//256,c.cz*16+(idx//16)%16
            if not S.supported(x,y,z) then
                W.setId(x,y,z,0)
                C.recordEdit(x,y,z,0,0)
            end
        end
    end
    if plantChecks then
        local D=require "doublegrass"
        local ordered={}
        for idx in pairs(plantChecks) do ordered[#ordered+1]=idx end
        table.sort(ordered) -- remove unsupported lower halves before auditing the uppers
        local function clear(x,y,z,id,meta)
            if not W.setId(x,y,z,id) then return false end
            C.recordEdit(x,y,z,id,meta)
            return true
        end
        for _,idx in ipairs(ordered) do
            D.repair(c.cx*16+idx%16,idx//256,c.cz*16+(idx//16)%16,clear)
        end
    end
end

-- Запомнить правку игрока (её и только её пишет сохранение).
function C.recordEdit(x, y, z, id, meta)
    local c=W.chunk(x//16,z//16)
    if c then markSeasonal(c,x,y,z,id,meta) end
    if meta and meta > 0 then id = id | (meta << 10) end
    local key = W.ckey(x // 16, z // 16)
    local e = C.edits[key]
    if not e then e = {}; C.edits[key] = e end
    local idx=(x & 15) + (z & 15) * 16 + y * 256
    local previous=e[idx];e[idx]=id
    local net=package.loaded.coop
    if net and net.state=="host" and previous~=id then net.changed(x,y,z,id) end
end

-- This player exports the game-side component API, not the editor ObjectRef API.
local function showMesh(obj,visible)
    local renderer=obj:GetRenderer()
    renderer.Layer=visible and "" or "chunks_cached"
    renderer.CastShadows,renderer.InReflections=visible,visible
end

local function placeObject(cx, sy, cz, kind, arrays, material)
    local key = W.skey(cx, sy, cz)
    local slot = C.objects[key]
    if arrays.n==0 then
        if slot and slot[kind] then
            DestroyObject(slot[kind]);slot[kind]=nil
            if not next(slot) then C.objects[key]=nil end
        end
        return
    end
    if not slot then slot = {}; C.objects[key] = slot end
    local obj = slot[kind]
    local created = not obj
    if created then
        obj = SpawnObject(string.format("Section %d %d %d %s", cx, sy, cz, kind))
        obj.Transform.Position = Vec3(cx * 16, sy * 16, cz * 16)
        slot[kind] = obj
    end
    local m = mesh()
    m.arrays(arrays)
    m.apply(obj)
    if created then
        SetMaterial(obj, material)
        local c=W.chunk(cx,cz)
        if c and c.hidden then showMesh(obj,false) end
    end
end

function C.buildSection(cx, sy, cz)
    local solid, liquid, ice = M.build(cx, sy, cz)
    placeObject(cx, sy, cz, "solid", solid, MAT_SOLID)
    placeObject(cx, sy, cz, "liquid", liquid, MAT_LIQUID)
    placeObject(cx, sy, cz, "ice", ice, "assets/materials/ice.sagemat")
    local key=W.skey(cx,sy,cz)
    W.dirty[key],W.seasonMesh[key]=nil,nil
end

-- Меш участка — по секции за раз: целиком участок строится десятки
-- миллисекунд, и при ходьбе каждый новый участок был заметным рывком кадра.
-- true — участок готов.
local function buildChunkStep(c, overBudget)
    local sy = c.nextSec or 0
    while sy < W.SECTIONS do
        if c.sec[sy] then C.buildSection(c.cx, sy, c.cz) end
        sy = sy + 1
        c.nextSec = sy
        if sy < W.SECTIONS and overBudget() then return false end
    end
    c.built = true
    c.nextSec = nil
    require("pig").chunkResidency(c.cx,c.cz)
    Resident.refresh(c.cx,c.cz)
    return true
end

local function dropMeshes(c)
    for sy = 0, W.SECTIONS - 1 do
        local key = W.skey(c.cx, sy, c.cz)
        local slot = C.objects[key]
        if slot then
            for _, o in pairs(slot) do DestroyObject(o) end
            C.objects[key] = nil
        end
        W.dirty[key],W.seasonMesh[key],W.seasonCollider[key]=nil,nil,nil
    end
    c.built, c.nextSec, c.hidden = nil, nil, nil
    require("pig").chunkResidency(c.cx,c.cz)
    Resident.refresh(c.cx,c.cz)
end

local function unloadChunk(c)
    local net=package.loaded.coopgame
    if net and net.keepChunk(c.cx,c.cz) then return end
    dropMeshes(c)
    require("crops").unload(c)
    W.chunks[W.ckey(c.cx, c.cz)] = nil
    Resident.refresh(c.cx,c.cz)
end

-- --- Генерация в фоновых задачах ------------------------------------------------
--
-- Участок строит genjob.lua в потоке воркера движка (tasks.run): главный поток
-- только ставит задачи (ближние — первыми) и забирает готовые секции. Задач в
-- полёте — по две на воркер: больше — лишняя память и устаревшие участки,
-- если игрок быстро улетел; меньше — воркеры простаивают.
C.pending = {}       -- [ключ участка] = номер задачи
C.inFlight = 0
C.orphans = {}
C.stats.genAsync = 0

function C.asyncGen()
    if C.forceSync or LaunchFlag("syncgen") then return false end
    return tasks ~= nil and tasks.run ~= nil and require("gen").seed ~= nil
end

function C.maxInFlight() return math.max(1, math.min(5, (tasks.workers() or 1) - 1)) end

function C.requestGenerate(cx, cz)
    local id=tasks.run("genjob","build",tostring(G.seed),cx,cz,G.version,G.forced or "",true)
    C.pending[W.ckey(cx,cz)]={id=id,cx=cx,cz=cz,seed=G.seed,version=G.version,biome=G.forced}
    C.inFlight = C.inFlight + 1
end

-- Забрать готовые участки (не больше нескольких за кадр — у каждого копия
-- секций). Участок, от которого игрок уже далеко, или из старого мира
-- (другое зерно), — выбрасывается.
function C.collectGenerated(pcx, pcz, accepts, overBudget)
    local got = false
    local taken = 0
    for i = #C.orphans, 1, -1 do
        if tasks.result(C.orphans[i]) ~= nil then table.remove(C.orphans, i) end
    end
    for k, p in pairs(C.pending) do
        local ok,top,secs,columns,biomes,heights,stage=tasks.result(p.id)
        if ok ~= nil then
            C.pending[k] = nil
            C.inFlight = C.inFlight - 1
            local dx, dz = p.cx - pcx, p.cz - pcz
            if ok and p.seed==G.seed and p.version==G.version and p.biome==G.forced and accepts(dx,dz)
                and not W.chunk(p.cx, p.cz) then
                local t = now()
                local c = W.newChunk(p.cx, p.cz)
                c.top,c.biomeBytes,c.heightMap=top,biomes,heights
                local decode=require("gensection").decode
                for sy=0,top do c.sec[sy]=decode(secs[sy+1]) end
                c.generated = true
                applyEdits(c)
                c.fluidRestoring=nil
                require("fluid").chunkLoaded(c,C.edits[W.ckey(c.cx,c.cz)])
                require("crops").trackColumns(c,columns)
                Resident.refresh(c.cx,c.cz)
                C.stats.gen = C.stats.gen + (now() - t)
                C.stats.genAsync = C.stats.genAsync + 1
                if stage and #stage==5 then
                    local sums=C.stats.genStages or {0,0,0,0,0}
                    for i=1,5 do sums[i]=sums[i]+stage[i] end
                    C.stats.genStages=sums
                    C.stats.genSamples=(C.stats.genSamples or 0)+1
                end
                got = true
                taken = taken + 1
            elseif not ok then
                logError("SAGE Craft: chunk generation task failed: " .. tostring(top))
                if G.version>=G.CLASSIC then C.genError=tostring(top) else C.forceSync=true end
            end
            if taken >= 4 or (overBudget and overBudget()) then break end
        end
    end
    return got
end

-- Порядок обхода — кольцами от центра.
-- A mesh needs the 8 lit neighbors. Each of those needs 8 generated
-- neighbors: add an exact square halo to the visible disc, not a larger disc.
-- The latter missed some diagonal dependencies and left holes forever.
local function inRing(dx, dz, r, halo)
    dx, dz = math.max(0, math.abs(dx) - halo), math.max(0, math.abs(dz) - halo)
    return dx*dx + dz*dz <= r*r
end
C.inRing = inRing

local plans = {}
local function buildOrder(r)
    if plans[r] then return table.unpack(plans[r]) end
    local gen, light, draw = {}, {}, {}
    for dx = -r-2, r+2 do
        for dz = -r-2, r+2 do
            local d2 = dx*dx + dz*dz
            local o = {dx,dz,d2}
            if inRing(dx,dz,r,2) then gen[#gen+1] = o end
            if inRing(dx,dz,r,1) then light[#light+1] = o end
            if d2 <= r*r then draw[#draw+1] = o end
        end
    end
    local function byDistance(a,b)
        if a[3] ~= b[3] then return a[3] < b[3] end
        if a[1] ~= b[1] then return a[1] < b[1] end
        return a[2] < b[2]
    end
    for _, list in ipairs({gen,light,draw}) do table.sort(list,byDistance) end
    plans[r] = {gen,light,draw}
    return gen,light,draw
end

local function setVisible(c, visible)
    if c.hidden == not visible then return end
    c.hidden = not visible
    require("pig").chunkResidency(c.cx,c.cz)
    Resident.refresh(c.cx,c.cz)
    for sy=0,W.SECTIONS-1 do
        local slot=C.objects[W.skey(c.cx,sy,c.cz)]
        if slot then
            for _, obj in pairs(slot) do showMesh(obj,visible) end
        end
    end
end

local function rebuildDirty(overBudget)
    if not next(W.dirty) then return false end
    local dirtyKeys = {}
    for key in pairs(W.dirty) do dirtyKeys[#dirtyKeys + 1] = key end
    for _, key in ipairs(dirtyKeys) do
        local sy = key % 16
        local ck = key // 16
        local cx, cz = W.chunkCoords(ck)
        local c = W.chunk(cx, cz)
        if c and c.built then
            C.buildSection(cx, sy, cz)
            C.stats.rebuilt = (C.stats.rebuilt or 0) + 1
            if overBudget() then return true end
        else
            W.dirty[key] = nil
        end
    end
    return next(W.dirty)~=nil
end

local function readyDirty(t0)
    for key,at in pairs(W.seasonCollider) do
        if at<=t0 then W.seasonCollider[key],W.colDirty[key]=nil,true end
    end
    for key, at in pairs(W.seasonMesh) do
        if at<=t0 then W.seasonMesh[key],W.dirty[key]=nil,true end
    end
end

function C.update(px,pz,budget,warmRadius)
    local r = math.min(C.radius,warmRadius or C.radius)
    local pcx,pcz = math.floor(px)//16,math.floor(pz)//16
    local center = W.ckey(pcx,pcz)
    local gen, light, draw = buildOrder(r)
    local t0 = now()
    local function overBudget() return budget and (now()-t0)*1000 >= budget end
    readyDirty(t0)

    if C._r ~= r or C._center ~= center then
        local shrinking = C._r and r < C._r
        C._settled, C._r, C._center = false,r,center
        C.retire = {}
        for _,c in pairs(W.chunks) do
            local dx,dz = c.cx-pcx,c.cz-pcz
            local keepData = inRing(dx,dz,r,shrinking and 2 or 3)
            local keepMesh = inRing(dx,dz,r,shrinking and 0 or 1)
            if c.built or c.nextSec then
                setVisible(c,inRing(dx,dz,r,0))
            end
            if not keepData or not keepMesh and (c.built or c.nextSec) then
                C.retire[#C.retire+1]={c,not keepData}
            end
        end
    end
    if C._settled then return rebuildDirty(overBudget) end
    if C.genError then return false end
    if C.inFlight>0 then
        for k,p in pairs(C.pending) do
            if not inRing(p.cx-pcx,p.cz-pcz,r,2) then
                if not (tasks.cancel and tasks.cancel(p.id)) then C.orphans[#C.orphans+1]=p.id end
                C.pending[k]=nil
                C.inFlight=C.inFlight-1
            end
        end
    end

    local retire = C.retire
    local retired = 0
    while #retire > 0 and (not budget or retired < 6) do
        local job = retire[#retire]
        retire[#retire]=nil
        if job[2] then unloadChunk(job[1]) else dropMeshes(job[1]) end
        retired=retired+1
        if overBudget() then return true end
    end
    -- Live edits come before background prefetch. Use the last part of the
    -- budget for streaming so continuous weather work cannot monopolize it.
    if next(W.dirty) then
        rebuildDirty(function() return budget and (now()-t0)*1000 >= budget*.55 end)
        if overBudget() then return true end
    end

    local busy = #retire>0
    local function accepts(dx,dz) return inRing(dx,dz,r,2) end
    if C.inFlight>0 or #C.orphans>0 then
        C.collectGenerated(pcx,pcz,accepts,overBudget)
        if overBudget() then return true end
    end
    local async = C.asyncGen()
    if async then
        local workers=C.maxInFlight()
        if budget and budget<=C.budgetMs then workers=math.min(workers,3) end
        local free=workers-C.inFlight-#C.orphans
        if budget and budget<=C.budgetMs then free=math.min(free,2) end
        for _,o in ipairs(gen) do
            if free<=0 then break end
            local cx,cz=pcx+o[1],pcz+o[2]
            if not W.atWorldBorder(cx,cz) and not W.chunk(cx,cz) and not C.pending[W.ckey(cx,cz)] then
                C.requestGenerate(cx,cz)
                free=free-1
            end
        end
        busy = busy or C.inFlight>0 or #C.orphans>0
    end

    -- Show the nearest available terrain first. Do not wait for distant
    -- lighting before uploading a nearby mesh.
    for _,o in ipairs(draw) do
        local cx,cz=pcx+o[1],pcz+o[2]
        local c=W.chunk(cx,cz)
        if c and not c.built and c.lit and neighborsReady(cx,cz,"lit") then
            local t=now()
            local done=buildChunkStep(c,overBudget)
            C.stats.mesh=C.stats.mesh+now()-t
            busy=true
            if not done or overBudget() then return true end
        end
    end
    for _,o in ipairs(light) do
        local cx,cz=pcx+o[1],pcz+o[2]
        local c=W.chunk(cx,cz)
        if c and not c.lit and neighborsReady(cx,cz,"generated") then
            local t=now()
            L.lightChunk(c)
            require("pig").chunkReady(cx,cz)
            C.stats.light=C.stats.light+now()-t
            busy=true
            -- Alternate lighting and meshing in-game; the loading screen
            -- can use a larger budget.
            if overBudget() or budget and budget<=C.budgetMs then return true end
        end
    end
    if not async then
        for _,o in ipairs(gen) do
            local cx,cz=pcx+o[1],pcz+o[2]
            if not W.atWorldBorder(cx,cz) and not W.chunk(cx,cz) and not C.pending[W.ckey(cx,cz)] then
                local t=now()
                local c=W.newChunk(cx,cz)
                local columns=G.generate(c)
                applyEdits(c)
                c.fluidRestoring=nil
                require("fluid").chunkLoaded(c,C.edits[W.ckey(c.cx,c.cz)])
                require("crops").trackColumns(c,columns)
                Resident.refresh(c.cx,c.cz)
                C.stats.gen=C.stats.gen+now()-t
                busy=true
                if overBudget() or budget and budget<=C.budgetMs then return true end
            end
        end
    end
    C._settled=not busy and not next(W.dirty) and true or false
    return not C._settled
end

function C.readyAround(px, pz, r)
    local pcx, pcz = math.floor(px) // 16, math.floor(pz) // 16
    for dz = -r, r do
        for dx = -r, r do
            local c = W.chunk(pcx + dx, pcz + dz)
            if not c or not c.built then return false end
        end
    end
    return true
end

function C.clear()
    require("colliders").clear()
    C._settled, C._center, C._r, C.retire = nil, nil, nil, {}
    C.genError,C.forceSync=nil,nil
    C.stats.genStages,C.stats.genSamples=nil,nil
    -- Задачи старого мира досчитаются, но их результат не нужен: номера — в
    -- сироты, их забирают и выбрасывают (иначе копии копились бы в движке).
    for _,p in pairs(C.pending) do
        if not (tasks.cancel and tasks.cancel(p.id)) then C.orphans[#C.orphans+1]=p.id end
    end
    C.pending, C.inFlight = {}, 0
    for _, c in pairs(W.chunks) do unloadChunk(c) end
    W.chunks = {}
    W.dirty = {}
    W.seasonMesh,W.seasonCollider={},{}
end

C.remoteData={}
function C.remoteReady(x,z)
    local cx,cz=math.floor(x)//16,math.floor(z)//16
    for dx=-1,1 do for dz=-1,1 do
        local c=W.chunk(cx+dx,cz+dz)
        if not c or not c.generated then return false end
    end end
    return true
end
function C.prepareRemote(x,z)
    local cx,cz=math.floor(x)//16,math.floor(z)//16
    for dx=-2,2 do for dz=-2,2 do
        if not W.atWorldBorder(cx+dx,cz+dz) and not W.chunk(cx+dx,cz+dz) then
            local c=W.newChunk(cx+dx,cz+dz)
            C.remoteData[W.ckey(c.cx,c.cz)]=true
            local columns=G.generate(c);applyEdits(c);c.fluidRestoring=nil
            require("fluid").chunkLoaded(c,C.edits[W.ckey(c.cx,c.cz)])
            require("crops").trackColumns(c,columns)
            return
        end
    end end
    for dx=-1,1 do for dz=-1,1 do
        local c=W.chunk(cx+dx,cz+dz)
        if c and not c.lit and neighborsReady(c.cx,c.cz,"generated") then
            L.lightChunk(c);Resident.refresh(c.cx,c.cz);require("pig").chunkReady(c.cx,c.cz)
            return
        end
    end end
end
function C.trimRemote(x,z)
    local cx,cz=math.floor(x)//16,math.floor(z)//16
    for key in pairs(C.remoteData) do
        local c=W.chunks[key]
        if not c then C.remoteData[key]=nil
        elseif not require("coopgame").keepChunk(c.cx,c.cz) and
            (math.abs(c.cx-cx)>C.radius+3 or math.abs(c.cz-cz)>C.radius+3) then
            unloadChunk(c);C.remoteData[key]=nil
        end
    end
end
return C
