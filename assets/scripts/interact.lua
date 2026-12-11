-- ---------------------------------------------------------------------------
-- interact.lua — добыча и постройка.
--
-- ЛКМ держат — блок трескается и ломается за время, зависящее от прочности
-- блока и инструмента в руке: «своим» инструментом нужного уровня — быстро и
-- с добычей, чужим или руками — медленно, а руда без кирки нужного уровня
-- не роняет ничего. ПКМ — поставить блок из выбранной ячейки к грани, в
-- которую смотрит прицел. Средняя — взять в руку такой же блок, если он есть
-- в рюкзаке.
--
-- Рамка выбранного блока — 12 тонких брусков, трещины — куб чуть больше
-- блока с плиткой стадии из атласа.
-- ---------------------------------------------------------------------------
local W = require "world"
local Snd = require "sounds"
local Plants = require "plants"
local DoubleGrass = require "doublegrass"
local Torch = require "torch"
local B = require "blocks"
local A = require "atlas"
local L = require "light"
local P = require "player"
local Inv = require "inventory"
local C = require "chunks"
local Anim = require "anim"
local Bo = require "bounds"
local Door = require "door"
local Ore = require "redstoneore"
local Fence = require "fence"

local Act = {}

Act.REACH = 5
Act.stats = {broken = 0, placed = 0, picked = 0}
local target
local mining = nil          -- {x, y, z, t}
local crack
local placeCooldown = 0
local breakCooldown = 0
local oreScriptBreak, oreScriptPlace, oreForcedPlace = false, false, false

-- Presentation is retraced after movement against the current world,
-- so a changed/broken block never leaves the previous frame's outline.
local Outline = require "blockoutline"
local outlineColor = Vec4(0, 0, 0, 0.4)
local outlineEdges, outlineX, outlineY, outlineZ, outlinePoints
function Act.drawOutline(ox, oy, oz, dx, dy, dz)
    if Act.hideOutline or not DrawWorldLine then return end
    local t = P.raycastGrid(Act.REACH, ox, oy, oz, dx, dy, dz)
    if not t or require("pig").raycast(ox, oy, oz, dx, dy, dz, math.min(3, t.dist)) then return end
    local edges
    if B.drawKind[t.id] == 12 then
        local mask = Bo.mask(t.id, t.meta, t.x, t.y, t.z)
        edges = Outline.edges(mask, require("blockshape").boxes(mask))
    elseif B.drawKind[t.id] == 14 then
        local key = "pane:" .. Bo.paneMask(t.x,t.y,t.z)
        edges = Outline.edges(key, Bo.collision(t.id,t.meta,t.x,t.y,t.z))
    elseif Fence.isWoodwork(t.id) then
        local layout,key=Fence.layout(t.id,t.meta,t.x,t.y,t.z)
        edges=Outline.edges("fence:"..key,layout.boxes)
    else
        edges = Outline.edges(table.concat(t.box, ","), {t.box})
    end
    if outlineEdges ~= edges or outlineX ~= t.x or outlineY ~= t.y or outlineZ ~= t.z then
        outlineEdges, outlineX, outlineY, outlineZ = edges, t.x, t.y, t.z
        outlinePoints = {}
        for i, s in ipairs(edges) do
            outlinePoints[i] = {Vec3(t.x+s[1], t.y+s[2], t.z+s[3]),
                                Vec3(t.x+s[4], t.y+s[5], t.z+s[6])}
        end
    end
    for _, s in ipairs(outlinePoints) do DrawWorldLine(s[1], s[2], outlineColor, 2) end
end

local crackKey, crackEmpty
local function showCrack(stage, t)
    if not crack then return end
    local key = stage .. ":" .. t.x .. ":" .. t.y .. ":" .. t.z .. ":" .. Ore.base(t.id) .. ":" .. (t.meta or 0)
    if B.drawKind[t.id]==12 then key=key..":"..Bo.mask(t.id,t.meta,t.x,t.y,t.z) end
    if B.drawKind[t.id]==14 then key=key..":"..Bo.paneMask(t.x,t.y,t.z) end
    if Fence.isFence(t.id) then key=key..":"..Fence.mask(t.x,t.y,t.z) end
    if key ~= crackKey then
        crackKey = key
        local arrays = require("mesher").single(t.id, t.meta or 0, A.destroyTile[stage], t.x, t.y, t.z)
        -- Блок без геометрии участка (сундук рисует модель; у 1.7.10 трещин на
        -- нём нет) — трещин нет. Пустой меш движок не принимает: ошибка
        -- обрывала кадр, и сундук нельзя было сломать — игра «зависала».
        crackEmpty = arrays.n == 0
        if not crackEmpty then
            local m = mesh()
            m.arrays(arrays)
            m.apply(crack)
            SetMaterial(crack, "assets/materials/crack.sagemat")
        end
    end
    crack.Transform.Position = crackEmpty and Vec3(0, -100, 0) or Vec3(t.x, t.y, t.z)
end

Act.showCrack = showCrack

local function hideCrack()
    if not crack then return end
    crack.Transform.Position = Vec3(0, -100, 0)
    crackKey = nil
end

function Act.init()
    crack = SpawnObject("Block Crack")
    crack.Transform.Position = Vec3(0, -100, 0)
end

-- Время добычи блока id инструментом из выбранной ячейки; и упадёт ли что-то.
function Act.breakTime(id)
    local d = B.byId[id]
    if not d or d.hard < 0 then return math.huge, false end
    if d.hard == 0 then return 0.05, true end
    local held = Inv.current()
    -- Инструмент — только предмет: у БЛОКА поле tool значит «чем его ломать»,
    -- и блок в руке не должен считаться лопатой без уровня.
    local tool = held and B.byId[held.id]
    if tool and tool.isBlock then tool = nil end
    local speed, tier = 1, 0
    if tool and tool.tool and tool.tool == d.tool then speed, tier = tool.speed, tool.tier end
    if tool and tool.tool == "sword" and B.isLeaves[id] then speed = 1.5 end
    -- Ножницы (ItemShears.func_150893_a): листва — 15, шерсть — 5.
    if tool and tool.shears then
        if B.isLeaves[id] then speed = 15 elseif d.name:find("wool") then speed = 5 end
    end
    local ok = (d.need or 0) <= tier
    -- Неподходящим инструментом (или руками по камню) — втрое дольше.
    local t = d.hard * (ok and 1.5 or 5) / speed
    return math.max(0.05, t), ok
end

-- Песок и гравий над пустотой падают: каждый блок столба над (x, y, z)
-- становится падающим телом (falling.lua) — снизу вверх, и столб летит вниз
-- целиком, как в Minecraft.
local function settle(x, y, z)
    local Fall = require "falling"
    if not Fall.passable(W.get(x, y, z)) then return end
    for yy = y + 1, W.HEIGHT - 1 do
        local id = W.get(x, yy, z)
        if not (B.byId[id] and B.byId[id].falls) then break end
        Act.setBlock(x, yy, z, 0)
        Fall.spawn(id, x, yy, z)
    end
end
Act.settle = settle

local Snow=require "snowblock"
local WATER, BUCKET, WATER_BUCKET=B.byName.water.id,B.byName.bucket.id,B.byName.water_bucket.id
local function isBucket(id) return id==BUCKET or id==WATER_BUCKET end
local PATH,GRASS,DIRT=B.byName.grass_path.id,B.byName.grass.id,B.byName.dirt.id

-- Поставить блок в мир: клетка, свет, пересборка, запись правки.
function Act.setBlock(x, y, z, id, meta, seasonal)
    if require("coop").guest() then return false end
    local old = W.raw(x,y,z)
    local prev = W.get(x, y, z)
    local previousMeta=old and (old>>W.META_SHIFT)&15 or 0
    local drift=seasonal and (prev==77 and (id==0 or id==77) or prev==0 and id==77)
    local batchAt=drift and Time.clock()+.85 or nil
    if not W.setId(x,y,z,id,seasonal,batchAt) then return false end
    -- Сундук заменён чем угодно — содержимое высыпается (один раз: хранилище удаляется).
    require("chest").replaced(x, y, z, prev, id)
    if meta then W.setMeta(x,y,z,meta,seasonal,batchAt) end
    C.recordEdit(x, y, z, id, meta)
    local relight=L.opacityOf(old)~=L.opacityOf(W.raw(x,y,z)) or B.emit[prev]~=B.emit[id]
    if relight then L.update(x,y,z) end
    -- Ice and water have equal opacity: the light grid may not need a write.
    if id==Snow.ICE and (prev~=id or relight) and W.blockLight(x,y,z)>=L.iceMeltLevel and L.onWarmIce then
        L.onWarmIce(L.pack(x,y,z))
    end
    -- Temporary snow layers can coalesce visually; actual light/placement
    -- and solid ice stay immediate, with no delay to interaction.
    W.markDirty(x,y,z,not relight and batchAt or nil)
    -- Грядка и пшеница: учёт клеток и соседи (onNeighborBlockChange).
    require("crops").onSet(x, y, z, id)
    require("columnplants").onSet(x,y,z)
    DoubleGrass.changed(x,y,z,prev,previousMeta,id,meta or 0,Act.setBlock,
        not Act.creative and Act.spillDoubleGrass or nil)
    -- Applies to direct placement and to world-side changes (falling sand,
    -- structures, etc.) and records the dirt conversion in the same save.
    if W.get(x,y-1,z)==PATH and B.materialIsSolid(id) then
        Act.setBlock(x,y-1,z,DIRT)
    end
    -- Leaf decay, melting and manual edits share this support check.
    -- The next call clears another layer if there was a supported stack.
    if W.get(x,y+1,z)==Snow.ID and not Snow.supported(x,y+1,z) then
        Act.setBlock(x,y+1,z,0)
    end
    if Torch.maySupport(prev) and (prev~=id or previousMeta~=(meta or 0)) then
        Torch.checkAround(x,y,z)
    end
    return true
end

-- Shared world-side replacement: simulated flow and buckets destroy
-- eligible plants with their usual drops, never waterlog solid geometry.
function Act.floodCell(x,y,z,level,fluidId)
    local raw=W.raw(x,y,z)
    if raw==nil then return false end
    local F=require "fluid"
    fluidId=fluidId or WATER
    if not F.types[fluidId] then return false end
    local old=W.get(x,y,z)
    if old==fluidId and W.meta(x,y,z)==level then return true end
    if old~=fluidId and not F.canDisplace(old) then return false end
    local oldMeta=W.meta(x,y,z)
    if not Act.setBlock(x,y,z,fluidId,level) then return false end
    if old~=0 and old~=fluidId then
        Plants.onBreak(old,x,y,z)
        local crops=require "crops"
        local drops=crops.isCrop(old) and crops.dropsOf(oldMeta) or Plants.dropsOf(old,false)
        -- A snow layer drops nothing when washed away (no shovel harvest).
        if not drops and old~=Snow.ID then
            local drop=B.dropOf(old)
            if drop then drops={{drop,B.dropCount(old)}} end
        end
        if drops then Plants.spill(drops,x,y,z) end
    end
    return true
end

function Act.spillDoubleGrass(x,y,z)
    Plants.spill(Plants.dropsOf(DoubleGrass.ID,false),x,y,z)
end

local Shape = require "blockshape"
local function hitMaterial(t)
    if not B.mixed[t.id] then return t.id end
    return Shape.materialAt(t.id,t.meta or 0,
        (t.hx or t.x)-t.x,(t.hy or t.y)-t.y,(t.hz or t.z)-t.z)
end

function Act.breakBlock(t)
    local id = t.id
    if id==DoubleGrass.ID and W.get(t.x,t.y,t.z)~=id then return end
    Act.stats.broken = Act.stats.broken + 1
    local _, ok = Act.breakTime(id)
    -- Звук поломки — до того, как клетка опустеет (материал — у блока).
    Snd.dig(hitMaterial(t), t.x, t.y, t.z)
    -- Содержимое печи — на землю, как в Minecraft.
    if require("furnace").isFurnace(id) then require("furnace").broken(t.x, t.y, t.z) end
    local below = W.get(t.x,t.y-1,t.z)
    local iceWater = id==Snow.ICE and (B.solid[below] or B.drawKind[below]==4)
    Act.setBlock(t.x, t.y, t.z, iceWater and Snow.WATER or 0)
    -- Дверь: вторая половина уходит следом, предмет — один, из нижней клетки.
    local dropX, dropY, dropZ = t.x, t.y, t.z
    if Door.isDoor(id) then dropX, dropY, dropZ = Door.onBreak(Act.setBlock, t.x, t.y, t.z, t.meta or W.meta(t.x, t.y, t.z)) end
    Plants.onBreak(id, t.x, t.y, t.z)
    -- Растение над сломанным блоком без опоры ломается само (checkAndDropBlock)
    -- и роняет то же, что при поломке рукой.
    local above = W.get(t.x, t.y + 1, t.z)
    if B.drawKind[above] == 3 then   -- факел — Torch.checkAround (у него своя опора)
        Act.setBlock(t.x, t.y + 1, t.z, 0)
        Plants.onBreak(above, t.x, t.y + 1, t.z)
        Plants.spill(Plants.dropsOf(above, false) or {{B.dropOf(above), 1}}, t.x, t.y + 1, t.z)
    end
    -- Факелы, державшиеся за этот блок, падают предметом.
    Torch.checkAround(t.x, t.y, t.z)
    -- Люки, державшиеся за этот блок, падают предметом.
    require("trapdoor").checkAround(Act.setBlock, t.x, t.y, t.z)
    -- Лестницы, державшиеся за этот блок, падают предметом.
    require("ladder").checkAround(Act.setBlock, t.x, t.y, t.z)
    -- Дверь, стоявшая на этом блоке, выпадает предметом.
    Door.checkSupport(Act.setBlock, t.x, t.y, t.z)
    local Drops = require "drops"
    local heldNow = Inv.current()
    local special = Plants.dropsOf(id, heldNow and B.byId[heldNow.id] and B.byId[heldNow.id].shears)
    -- Пшеница: семя, а зрелая — пшеница и до трёх семян (BlockCrops).
    if require("crops").isCrop(id) then special = require("crops").dropsOf(t.meta or 0) end
    local one,two=Shape.materials(id,t.meta or 0)
    if one then
        for _,part in ipairs({one,two}) do
            local _, canHarvest=Act.breakTime(part)
            if canHarvest then Drops.spawn(part,1,dropX+0.5,dropY+0.5,dropZ+0.5) end
        end
    elseif special then
        -- Листва и трава: свои шансы (саженцы, яблоки, семена; ножницами — блок).
        if id~=DoubleGrass.ID or not Act.creative then Plants.spill(special, t.x, t.y, t.z) end
    elseif ok then
        local drop = Act.harvestDrop(id, math.random())
        if drop then
            local count = id==Snow.ID and Snow.harvest(t.meta)
                or (B.drawKind[id]==12 and (t.meta or 0)&8~=0 and 2 or B.dropCount(id))
            Drops.spawn(drop,count,dropX+.5,dropY+.5,dropZ+.5)
        end
        if not Act.creative then
            local xp = B.xpOf(id)
            if xp > 0 then require("experience").spawn(t.x+.5,t.y+.5,t.z+.5,xp) end
        end
    end
    -- Усталость за поломку блока (Block.harvestBlock: 0.025).
    require("hud").addExhaustion(0.025)
    -- 64 осколка сеткой 4×4×4 (addBlockDestroyEffects) — из метаданных до поломки.
    require("particles").destroy(hitMaterial(t), one and 8 or t.meta or 0, t.x, t.y, t.z)
    -- Мотыга от поломки блоков не изнашивается (у ItemHoe нет onBlockDestroyed).
    local hd = heldNow and B.byId[heldNow.id]
    if not (hd and hd.tool == "hoe") then Inv.wearTool() end
    settle(t.x, t.y, t.z)
end

-- Блок, который открывается по ПКМ (печь, верстак), — с Shift нет.
local function activates(t)
    if not t or (IsActionDown("Sneak") and (Inv.current() or Inv.current("off"))) then return false end
    return require("furnace").isFurnace(t.id) or t.id == B.byName.crafting_table.id or Door.isDoor(t.id)
        or require("chest").isChest(t.id)
        or require("trapdoor").isTrapdoor(t.id) or Fence.isGate(t.id)
end

local function softSnow(x,y,z,id)
    return Snow.canReplace(id or W.get(x,y,z),W.meta(x,y,z))
end
local function placeCell(t)
    if t.id==B.byName.tallgrass.id or softSnow(t.x,t.y,t.z,t.id) then return t.x,t.y,t.z end
    return t.x+t.nx,t.y+t.ny,t.z+t.nz
end

local function planSlab(t,id)
    local d=B.byId[id]
    local x,y,z=placeCell(t)
    local tall=B.byName.tallgrass.id
    local final,meta=id,nil
    local oldMeta=t.meta or 0
    if Shape.merges(d,oldMeta,t.nx,t.ny,t.nz) then
        final,meta=Shape.combine(t.id,oldMeta,id)
        if final then x,y,z=t.x,t.y,t.z else final=id end
    end
    if not meta then
        local hx,hy,hz=t.hx,t.hy,t.hz
        if not hx then
            local ex,ey,ez=P.eye()
            local dx,dy,dz=P.lookDir()
            hx,hy,hz=ex+dx*t.dist,ey+dy*t.dist,ez+dz*t.dist
        end
        local orient=d.shape=="vertical" and Shape.verticalPlacement or nil
        meta=orient and orient(d,t,hx-t.x,hy-t.y,hz-t.z,P.yaw)
            or Shape.placeMeta(d,t.nx,t.ny,t.nz,hx-t.x,hy-t.y,hz-t.z,P.yaw)
        local cur=W.get(x,y,z)
        if cur~=0 and B.drawKind[cur]~=4 and cur~=tall and not softSnow(x,y,z,cur) then
            local other=W.meta(x,y,z)
            if ((other ~ meta) & (d.shape=="vertical" and 3 or 1))~=1 then return end
            final,meta=Shape.combine(cur,other,id)
            if not final then return end
        end
    end
    if y<0 or y>=W.HEIGHT or not P.canPlace(x,y,z,final,meta) then return end
    return {x=x,y=y,z=z,id=final,meta=meta}
end

local function place(t,hand,skipActivation)
    if require("furnace").isFurnace(t.id) and not skipActivation and activates(t) then
        Act.openFurnace = {x = t.x, y = t.y, z = t.z}
        return
    end
    if t.id == B.byName.crafting_table.id and not skipActivation and activates(t) then
        Act.openTable = true
        return
    end
    -- Сундук (onBlockActivated): окно, если сверху не глухой куб; иначе
    -- ничего (и блок на сундук не ставится — ПКМ ушёл на сундук).
    if require("chest").isChest(t.id) and not skipActivation and activates(t) then
        require("chest").open(t.x, t.y, t.z)
        return
    end
    -- Дверь (onBlockActivated): ПКМ по любой половине — открыть/закрыть всю.
    if Door.isDoor(t.id) and not skipActivation and activates(t) then
        Door.toggle(Act.setBlock, t.x, t.y, t.z)
        Anim.swingItem(hand)
        return
    end
    -- Люк (onBlockActivated): ПКМ — открыть/закрыть.
    if require("trapdoor").isTrapdoor(t.id) and not skipActivation and activates(t) then
        require("trapdoor").toggle(Act.setBlock, t.x, t.y, t.z)
        Anim.swingItem(hand)
        return true
    end
    if Fence.isGate(t.id) and not skipActivation and activates(t) then
        if Fence.toggle(Act.setBlock,t.x,t.y,t.z,P.yaw) then Anim.swingItem(hand); return true end
        return
    end
    local held = Inv.current(hand)
    if not held then return end
    local d = B.byId[held.id]
    if held.id~=Snow.ID and softSnow(t.x,t.y,t.z,t.id) then
        -- Treat the occupied cell as the top of its supporting block.
        local hit={}
        for k,v in pairs(t) do hit[k]=v end
        hit.nx,hit.ny,hit.nz=0,1,0
        t=hit
    end
    -- Предмет «дверь» (ItemDoor): только на верх блока, две половины сразу.
    if d and d.places == "door_wood" then
        if t.ny ~= 1 then return end
        local x,y,z=placeCell(t)
        if Door.place(Act.setBlock,x,y,z,P.yaw) then
            Act.stats.placed = Act.stats.placed + 1
            Inv.useOne(hand)
            Anim.swingItem(hand)
            return true
        end
        return
    end
    if not d or not d.isBlock then return end
    if held.id==Snow.ID then
        local x,y,z,level=Snow.plan(t)
        if x and P.canPlace(x,y,z,Snow.ID,level) and Act.setBlock(x,y,z,Snow.ID,level) then
            -- When a player builds on a full seasonal stack its support
            -- also becomes permanent, so thaw cannot remove the placement.
            if W.get(x,y-1,z)==Snow.ID and W.meta(x,y-1,z)==15 then
                Act.setBlock(x,y-1,z,Snow.ID,7)
            end
            Act.stats.placed=Act.stats.placed+1
            Snd.place(Snow.ID,x,y,z)
            Inv.useOne(hand)
            Anim.swingItem(hand)
            return true
        end
        return
    end
    if d.shape=="vertical" or d.shape=="slab" then
        local p=planSlab(t,held.id)
        if p and Act.setBlock(p.x,p.y,p.z,p.id,p.meta) then
            Act.stats.placed=Act.stats.placed+1
            Snd.place(held.id,p.x,p.y,p.z);Inv.useOne(hand);Anim.swingItem(hand)
            settle(p.x,p.y-1,p.z);Torch.checkAround(p.x,p.y,p.z)
            return true
        end
        return
    end
    local x, y, z = placeCell(t)
    -- В траву ставится поверх (трава заменяется: isReplaceable — только у
    -- высокой травы, не у цветов и саженцев).
    local tall = B.byName.tallgrass.id
    if t.id == tall or t.id==DoubleGrass.ID then x, y, z = t.x, t.y, t.z end
    local cur = W.get(x, y, z)
    local shapedMeta
    if d.shape then
        local shape=require "blockshape"
        local ex,ey,ez=P.eye()
        local dx,dy,dz=P.lookDir()
        local hx,hy,hz=t.hx or (ex+dx*t.dist),t.hy or (ey+dy*t.dist),t.hz or (ez+dz*t.dist)
        shapedMeta=shape.placeMeta(d,t.nx,t.ny,t.nz,hx-t.x,hy-t.y,hz-t.z,P.yaw)

    end
    if cur ~= 0 and B.drawKind[cur] ~= 4 and cur ~= tall and cur~=DoubleGrass.ID and not softSnow(x,y,z,cur) then return end
    if y < 0 or y >= W.HEIGHT then return end
    -- Трава, цветы, саженцы — на траву или землю (BlockBush.canPlaceBlockOn);
    -- тростник и факел — на твёрдую опору.
    local below = W.get(x, y - 1, z)
    local meta=shapedMeta
    local columns=require "columnplants"
    if columns.is(held.id) then
        if B.drawKind[cur]==4 or not columns.supports(held.id,x,y,z,false) then return end
    elseif d.draw == "cross" then
        if held.id==DoubleGrass.ID then if not DoubleGrass.soil(below) then return end
        elseif not Plants.soil(below) then return end
    elseif d.draw == "torch" then
        -- Факел: ориентация — по грани клика (на стену или на пол), опора
        -- обязана держать этой стороной.
        if Fence.isFence(t.id) and t.ny~=1 then return end
        meta = Torch.metaFor(x, y, z, t.nx, t.ny, t.nz)
        if not meta then return end
    elseif d.draw == "cross" and not B.opaque[below] then return
    elseif d.draw == "trapdoor" then
        -- Люк (onBlockPlaced): только боковая грань; вверху клетки — если
        -- попали в верхнюю половину грани (hitY оригинала).
        local _, ey = P.eye()
        local _, ly = P.lookDir()
        local hitY = ey + ly * t.dist - t.y
        meta = require("trapdoor").metaFor(x, y, z, require("particles").sideOf(t.nx, t.ny, t.nz), hitY)
        if not meta then return end
    elseif d.draw == "fence_gate" then
        meta=Fence.facing(P.yaw)
    elseif d.draw == "ladder" then
        -- Лестница (onBlockPlaced): сторона — по грани клика, опора сзади.
        meta = require("ladder").metaFor(x, y, z, require("particles").sideOf(t.nx, t.ny, t.nz))
        if not meta then return end
    elseif B.isLog[held.id] then
        meta=B.logMeta(t.nx,t.ny,t.nz)
    elseif d.facing then
        -- Печь, тыква — лицом к игроку (onBlockPlacedBy).
        meta = B.placeMeta(held.id, P.yaw)
    end
    -- Сундук: не больше одного соседа-сундука без своей пары; сторона — к
    -- игроку и общая с парой.
    local chestPair
    if require("chest").isChest(held.id) then
        if not require("chest").canPlace(x, y, z) then return end
        meta, chestPair = require("chest").placeMeta(x, y, z, P.yaw)
    end
    -- Внутрь игрока — нельзя, но мешает только НАСТОЯЩАЯ коробка столкновения
    -- блока с его метаданными (canPlaceEntityOnSide): лестница — пластина у
    -- стены, факел и растение — ничего. Раньше проверка шла до расчёта
    -- стороны, и лестница считалась полным кубом: у соседней стены не ставилась.
    if not P.canPlace(x, y, z, held.id, meta) then return end
    local placed
    if held.id==DoubleGrass.ID then
        placed=DoubleGrass.place(x,y,z,Act.setBlock)
    else
        placed=Act.setBlock(x,y,z,held.id,meta)
    end
    if placed then
        Act.stats.placed = Act.stats.placed + 1
        Snd.place(held.id, x, y, z)
        Plants.onPlace(held.id, x, y, z)
        if require("chest").isChest(held.id) then require("chest").placed(x, y, z, meta, chestPair, Act.setBlock) end
        Inv.useOne(hand)
        Anim.swingItem(hand)
        settle(x, y - 1, z)
        Torch.checkAround(x, y, z)
        return true
    end
end

function Act.logSelfCheck(P)
    local x,z=math.floor(P.pos.x)+5,math.floor(P.pos.z)+5
    local y=math.min(W.HEIGHT-3,math.max(95,math.floor(P.pos.y)+10))
    local stone=B.byName.stone.id
    local selected,prev=Inv.selected,Inv.slots[Inv.selected]
    local dirs={{1,0,0,4},{-1,0,0,4},{0,1,0,0},{0,-1,0,0},{0,0,1,8},{0,0,-1,8}}
    local old={}
    local function keep(xx,yy,zz)
        old[#old+1]={xx,yy,zz,W.get(xx,yy,zz),W.meta(xx,yy,zz)}
    end
    keep(x,y,z)
    for _,v in ipairs(dirs) do keep(x+v[1],y+v[2],z+v[3]) end
    local cases,slabCases=0,0
    local oldYaw=P.yaw
    local ok,why=pcall(function()
        assert(Act.setBlock(x,y,z,stone),"fixture")
        for _,name in ipairs(B.logMaterials) do
            local id=B.byName[name].id
            local slab,vertical=B.byName[name.."_slab"],B.byName[name.."_vertical_slab"]
            local recipe=require("crafting").match({{id=id},{id=id},{id=id}},{size=3})
            assert(recipe and recipe.out==slab.id and recipe.n==6,"recipe "..name)
            assert(Shape.mask(slab.id,0)==15 and Shape.mask(slab.id,1)==240 and Shape.mask(vertical.id,0)==0xAA,"half shape")
            local pack,meta=Shape.combine(slab.id,0,B.byName.stone_slab.id)
            assert(pack and B.mixed[pack][1]==slab.id and Shape.mask(pack,meta)==255,"mixed slab")
            local tiles=require("atlas").blockTiles[id]
            for _,v in ipairs(dirs) do
                local nx,ny,nz,want=table.unpack(v)
                local xx,yy,zz=x+nx,y+ny,z+nz
                Act.setBlock(xx,yy,zz,0)
                Inv.slots[selected]={id=id,n=1}
                place({id=stone,x=x,y=y,z=z,nx=nx,ny=ny,nz=nz,dist=2})
                assert(W.get(xx,yy,zz)==id and W.meta(xx,yy,zz)==want,"placement "..name)
                local axis=nx~=0 and 1 or nz~=0 and 3 or 2
                assert(B.logAxis(want)==axis and B.logTile(tiles,want,axis)==tiles.top,"end grain")
                local edit=C.edits[W.ckey(xx//16,zz//16)]
                assert(edit[(xx&15)+16*(zz&15)+256*yy] == (id | (want<<10)),"saved orientation")
                cases=cases+1
            end
            local direct= require("crafting").match({{id=slab.id}},{size=2})
            assert(direct and direct.out==vertical.id,"vertical slab recipe")
            -- Both sides just next to the seam, for each camera direction.
            for _,a in ipairs({{0,3,2},{90,1,0},{180,3,2},{270,1,0}}) do
                P.yaw=a[1]
                for q=2,3 do
                    local u=q==2 and 0.49 or 0.51
                    Act.setBlock(x,y+1,z,0)
                    Inv.slots[selected]={id=vertical.id,n=1}
                    place({id=stone,x=x,y=y,z=z,nx=0,ny=1,nz=0,hx=x+u,hy=y+1,hz=z+u})
                    assert(W.get(x,y+1,z)==vertical.id and W.meta(x,y+1,z)==a[q],"hit-aligned slab")
                    local box=Shape.boxes(Shape.mask(vertical.id,a[q]))[1]
                    assert((box[4]-box[1])*(box[6]-box[3])==0.5 and box[5]-box[2]==1,"collision size")
                    slabCases=slabCases+1
                end
            end
        end
    end)
    Inv.slots[selected],P.yaw=prev,oldYaw
    for _,v in ipairs(old) do Act.setBlock(table.unpack(v)) end
    return "LOGCHECK: "..(ok and "PASS " or "FAIL ")..cases.."/36 "..(ok and "axes recipes mixed saves; vertical placements="..slabCases.."/48" or tostring(why))
end

function Act.winterSupportCheck(P)
    local x,z=math.floor(P.pos.x)+6,math.floor(P.pos.z)-6
    local y=math.min(W.HEIGHT-4,math.max(96,math.floor(P.pos.y)+10))
    local y0,y1,y2=W.get(x,y,z),W.get(x,y+1,z),W.get(x,y+2,z)
    local m0,m1,m2=W.meta(x,y,z),W.meta(x,y+1,z),W.meta(x,y+2,z)
    Act.setBlock(x,y,z,B.byName.leaves.id)
    Act.setBlock(x,y+1,z,Snow.ID,15,true)
    Act.setBlock(x,y+2,z,Snow.ID,0)
    require("plants").decayTick(x,y,z)
    local ok=W.get(x,y,z)==0 and W.get(x,y+1,z)==0 and W.get(x,y+2,z)==0
    Act.setBlock(x,y,z,y0,m0);Act.setBlock(x,y+1,z,y1,m1);Act.setBlock(x,y+2,z,y2,m2)
    local cal=require("seasoncalendar")
    local dates=cal.chestFestiveFor(12) and cal.chestFestiveFor(1) and cal.chestFestiveFor(2) and not cal.chestFestiveFor(3)
    return "SNOWSUPPORTCHECK: "..(ok and dates and "PASS " or "FAIL ").."leaf_decay="..tostring(ok).." chest_season="..tostring(dates)
end

-- Что роняет блок id при броске roll (0..1). Гравий (BlockGravel.
-- getItemDropped): с шансом 1/10 кремень ВМЕСТО себя, а не вдобавок —
-- иначе каждый блок возвращал и гравий, и кремень (бесконечный кремень).
function Act.harvestDrop(id, roll)
    local d = B.byId[id]
    if d and d.flint and roll < d.flint then return B.byName.flint.id end
    return B.dropOf(id)
end

-- ПКМ с предметом — «использовать» (еда, лук, карта), а не ставить блок.
-- Предмет, который ставит блок (дверь: places), — постановка.
function Act.breadSelfCheck(P)
    local def,wheat=B.byName.bread,B.byName.wheat.id
    local ingredients={{id=wheat},{id=wheat},{id=wheat}}
    local r=require("crafting").match(ingredients,{size=3})
    assert(r and r.out==def.id and r.n==1 and B.maxStack(def.id)==64,"bread recipe")
    local H=require "hud"
    local sel=Inv.selected
    local prev,food,saturation,use=Inv.slots[sel],H.food,H.saturation,Anim.use
    local pass,err=pcall(function()
        Inv.slots[sel]={id=def.id,n=2}
        H.food,H.saturation,Anim.use=10,0,nil
        Act.startUse(Inv.current(),def)
        assert(Anim.use and Anim.use.count==32,"bread use")
        for i=1,31 do Anim.simulationTick(P,def.id,sel) end
        assert(H.food==10 and Inv.current().n==2,"bread consumed early")
        Anim.simulationTick(P,def.id,sel)
        assert(H.food==15 and H.saturation==6 and Inv.current().n==1 and not Anim.use,"bread result")
    end)
    Inv.slots[sel],H.food,H.saturation,Anim.use=prev,food,saturation,use
    assert(pass,err)
    return "BREADCHECK: PASS recipe, 32 ticks, +5 food, +6 saturation, one consumed"
end

function Act.isUseItem(d)
    return d ~= nil and not d.isBlock and not d.places
end

-- actions — для автопрогона: {breaking = bool, place = bool}.
-- A press owns at most one hand. Continuous placement may repeat in that
-- hand, but depletion or a failed later attempt never switches to the other.
local rightHand
local function usingHand() return Anim.use or Anim.offUse end
function Act.cancelHandUse()
    if require("coop").guest() then require("coop").command("cancelUse",{}) end
    rightHand=IsActionDown("Place") and "block" or nil
    Anim.stopUse()
    Anim.stopOffUse()
end

local function flatten(t,hand)
    if t.ny==-1 or W.get(t.x,t.y,t.z)~=GRASS or W.get(t.x,t.y+1,t.z)~=0 then return false end
    if not Act.setBlock(t.x,t.y,t.z,PATH) then return false end
    if not Act.creative then Inv.wearTool(hand) end
    Snd.event("item.shovel.flatten",t.x+.5,t.y+.5,t.z+.5,1,1)
    Anim.swingItem(hand)
    return true
end

local function tryHand(t,pig,edge,hand)
    local held=Inv.current(hand)
    local d=held and B.byId[held.id]
    if not d then return false end
    if pig and require("pig").interact(pig,held) then Inv.useOne(hand);return true end
    if d.use then return Act.startUse(held,d,hand) end
    if d.name=="snowball" or isBucket(held.id) then return edge and Act.useItem(held,d,hand) or false end
    if t and d.tool=="shovel" and d.uses then return edge and flatten(t,hand) or false end
    if d.name=="bone_meal" and t then
        if Plants.boneMeal(t.x,t.y,t.z) then
            Inv.useOne(hand);Anim.swingItem(hand);return true
        end
        if require("crops").boneMeal(t.x,t.y,t.z) then
            Plants.happy(t.x,t.y,t.z,.25)
            Inv.useOne(hand);Anim.swingItem(hand);return true
        end
        return false
    end
    if t and (d.tool=="hoe" or d.plants) then
        if require("crops").use(t,held,hand) then Anim.swingItem(hand);return true end
        return false
    end
    if Act.isUseItem(d) then return Act.useItem(held,d,hand) or false end
    return t and place(t,hand,true) or false
end

function Act.rightClick(t,pig,edge,locked)
    if locked then
        local d=Inv.current(locked)
        if d and (B.byId[d.id].name=="snowball" or isBucket(d.id)) then return nil end
        return tryHand(t,pig,edge,locked) and locked or nil
    end
    if activates(t) then place(t,"main");return "block" end
    if tryHand(t,pig,edge,"main") then return "main" end
    if tryHand(t,pig,edge,"off") then return "off" end
end

function Act.update(dt, actions)
    if require("coop").guest() then return end
    -- Существо под прицелом (getMouseOver): ближе блока и не дальше 3 блоков
    -- в выживании — тогда блок не выбран, ЛКМ бьёт, ПКМ — взаимодействие.
    local Pig = require "pig"
    do
        local ox, oy, oz = P.eye()
        local dx, dy, dz = P.lookDir()
        -- Same voxel ray as the outline: even a fresh layer of snow is
        -- selectable before the deferred Jolt mesh catches up.
        target = P.raycastGrid(Act.REACH, ox, oy, oz, dx, dy, dz)
        if target then
            local t=target.dist
            target.hx,target.hy,target.hz=ox+dx*t,oy+dy*t,oz+dz*t
        end
        local reach = math.min(3, target and target.dist or 3)
        local pig, distance = Pig.raycast(ox, oy, oz, dx, dy, dz, reach)
        Act.zombie = require("zombie").raycast(ox, oy, oz, dx, dy, dz, distance or reach)
        Act.pig = not Act.zombie and pig or nil
        if Act.pig or Act.zombie then target = nil end
    end
    local scriptedBreak = actions and actions.breaking
    local scriptedPlace = actions and actions.place
    local breaking, placing = scriptedBreak, scriptedPlace
    if breaking == nil then breaking = IsActionDown("Break") end
    if placing == nil then placing = IsActionDown("Place") or Act.forcePlace end
    local oreBreakEdge = scriptedBreak == true and not oreScriptBreak
    local orePlaceEdge = scriptedPlace == true and not oreScriptPlace
    if scriptedPlace == nil then
        orePlaceEdge = WasActionPressed("Place") or Act.forcePlace and not oreForcedPlace
    end
    oreScriptBreak, oreScriptPlace, oreForcedPlace = scriptedBreak == true, scriptedPlace == true, Act.forcePlace == true
    if Act.forceSwing then Anim.swingItem() end
    placeCooldown = math.max(0, placeCooldown - dt)
    breakCooldown = math.max(0, breakCooldown - dt)

    if Act.forceCrack and target then
        -- Отладка снимков: показать трещину этой стадии на блоке под прицелом.
        showCrack(Act.forceCrack, target)
    end

    -- Удар по воздуху — один взмах на нажатие; по блоку — непрерывно
    -- (swingItem каждый тик, новый взмах — с середины прошлого).
    local hitPressed = (actions and actions.breaking) == nil and WasActionPressed("Break")
    if hitPressed then Anim.swingItem() end
    -- A hit is a press, not every new block under a held mouse button.
    if hitPressed or oreBreakEdge then Ore.touchTarget(target) end
    -- Удар существа — один на нажатие (clickMouse → attackEntity).
    if hitPressed then
        if Act.zombie then require("zombie").attack(Act.zombie, P, Inv.current())
        elseif Act.pig then Pig.attack(Act.pig, P, Inv.current()) end
    end
    if breaking and target and breakCooldown == 0 then
        Anim.swingItem()
        -- Другой блок под прицелом — прогресс и счёт ударов заново (1.7.10).
        if not mining or mining.x ~= target.x or mining.y ~= target.y or mining.z ~= target.z then
            mining = {x = target.x, y = target.y, z = target.z, t = 0, nextHit = 0}
        end
        mining.t = mining.t + dt
        -- Удар — каждые 4 игровых тика (0.2 с), первый — сразу.
        while mining.t >= mining.nextHit do
            Snd.hit(hitMaterial(target), target.x, target.y, target.z)
            mining.nextHit = mining.nextHit + 4 / 20
        end
        -- Осколок у грани удара — каждый тик добычи (addBlockHitEffects).
        mining.nextFx = mining.nextFx or 0
        while mining.t >= mining.nextFx do
            local Pt = require "particles"
            Pt.hit(hitMaterial(target), B.mixed[target.id] and 8 or target.meta or 0, target.x, target.y, target.z, Pt.sideOf(target.nx, target.ny, target.nz))
            mining.nextFx = mining.nextFx + 1 / 20
        end
        local need = Act.breakTime(target.id)
        local stage = math.min(9, math.floor(mining.t / need * 10))
        mining.stage = stage
        showCrack(stage, target)
        if mining.t >= need then
            Act.breakBlock(target)
            mining = nil
            -- Пауза перед следующим блоком — 5 тиков, как у 1.7.10.
            breakCooldown = 5 / 20
            hideCrack()
        end
    else
        mining = nil
        -- Принудительная стадия (снимки) держится на блоке и без удара.
        if not (Act.forceCrack and target) then hideCrack() end
    end

    if orePlaceEdge and not usingHand() then Ore.touchTarget(target) end
    if placing then
        if not usingHand() then
            local main=Inv.current()
            local off=Inv.current("off")
            local snow=B.byName.snowball.id
            local immediate=orePlaceEdge and not rightHand and not activates(target)
                and (main and (main.id==snow or isBucket(main.id))
                    or off and isBucket(off.id) or not main and off and off.id==snow)
            if placeCooldown==0 or immediate then
                local used=rightHand~="block" and Act.rightClick(target,Act.pig,orePlaceEdge,rightHand)
                if used then
                    rightHand=used=="block" and "block" or used
                    placeCooldown=.22
                end
            end
        end
    else
        placeCooldown=0
        rightHand=nil
        local u=Anim.stopUse() or Anim.stopOffUse()
        if u and u.action=="bow" then Act.releaseBow(u) end
    end


    if WasActionPressed("Pick") and target then
        for i = 1, 9 do
            local s = Inv.slots[i]
            -- Дверь в мире — блок, в руке — предмет (Block.getItem).
            local want = B.byId[target.id] and B.byId[target.id].item and B.byName[B.byId[target.id].item].id or target.id
            if B.mixed[target.id] then want=hitMaterial(target) end
            if s and s.id == want then Inv.select(i); return end
        end
    end
    -- Q — один предмет из выбранной ячейки, Ctrl+Q — всю стопку
    -- (dropOneItem(GuiScreen.isCtrlKeyDown())).
    if WasActionPressed("Drop") then
        local s = Inv.current()
        if s then
            local all = Input.is_key_down("LeftControl") or Input.is_key_down("Control")
            local n = all and s.n or 1
            require("drops").throwFromPlayer(s.id, n, s.wear)
            if all then Inv.slots[Inv.selected] = nil else Inv.useOne() end
        end
    end
end

-- --- Использование предметов (ПКМ) ----------------------------------------

-- Звук еды или питья у игрока (EntityPlayer.updateItemUse).
local function useSound(kind)
    local x, y, z = require("player").eye()
    if kind == "eat" then Snd.eat(x, y, z) else Snd.drink(x, y, z) end
end

-- Каждый тик использования: звук, когда до конца осталось не больше 25
-- тиков и их число кратно 4 (EntityPlayer.onUpdate) — при 32 тиках это
-- 24, 20, 16, 12, 8, 4 и ещё один в конце (onItemUseFinish).
local function useTick(kind)
    return function(u)
        if u.count <= 25 and u.count % 4 == 0 then useSound(kind) end
    end
end

-- Начать использовать: еда и питьё — 32 тика, лук и меч — пока держат.
function Act.startUse(stack,d,hand)
    local function begin(action,duration,finish)
        local callback=finish and function(u) if Inv.current(hand)==stack then finish(u) end end
        local onTick=(action=="eat" or action=="drink") and useTick(action) or nil
        if hand=="off" then Anim.startOffUse(stack,action,duration,callback,onTick)
        else Anim.startUse(stack.id,action,duration,callback,onTick) end
        return true
    end
    if d.use=="eat" then
        local Hud=require "hud"
        if Hud.HUNGER and Hud.food>=20 then return false end
        return begin("eat",32,function()
            useSound("eat")
            Hud.eat(d.food,d.sat)
            Inv.useOne(hand)
            local x,y,z=P.eye();Snd.burp(x,y,z)
        end)
    elseif d.use=="drink" then
        return begin("drink",32,function()
            useSound("drink")
            Inv.useOne(hand)
            if Inv.current(hand) then Inv.add(B.byName.glass_bottle.id,1)
            else Inv.setHand(hand,{id=B.byName.glass_bottle.id,n=1}) end
        end)
    elseif d.use=="block" then
        return begin("block",72000)
    elseif d.use=="bow" then
        local arrows=Inv.current("off")
        if Inv.count(B.byName.arrow.id)>0 or arrows and arrows.id==B.byName.arrow.id or Act.creative then
            return begin("bow",72000)
        end
    end
    return false
end


-- Выстрел при отпускании (ItemBow.onPlayerStoppedUsing).
function Act.releaseBow(u)
    local Ar = require "arrows"
    local power = Ar.power(u.max - u.count)
    if not power then return end
    local arrow=B.byName.arrow.id
    local off=Inv.current("off")
    if not Act.creative and Inv.count(arrow)==0 and (not off or off.id~=arrow) then return end
    if not Ar.fire(P,power) then return end
    if not Act.creative then
        if off and off.id==arrow then Inv.useOne("off") else Inv.take(arrow,1) end
    end
end

-- Предметы без «использования», но с действием по ПКМ.
local function useBucket(stack,hand)
    local empty=stack.id==BUCKET
    local ox,oy,oz=P.eye()
    local dx,dy,dz=P.lookDir()
    local hit=P.raycastGrid(Act.REACH,ox,oy,oz,dx,dy,dz,empty)
    if not hit then return false end
    if empty then
        if hit.id~=WATER or W.get(hit.x,hit.y,hit.z)~=WATER or W.meta(hit.x,hit.y,hit.z)~=0 then
            return false
        end
        if not Act.setBlock(hit.x,hit.y,hit.z,0) then return false end
        -- ItemBucket 1.7.10: creative removes the source, keeping an empty bucket.
        if not Act.creative then
            Inv.useOne(hand)
            if not Inv.current(hand) then
                Inv.setHand(hand,{id=WATER_BUCKET,n=1})
            elseif Inv.add(WATER_BUCKET,1)>0 then
                require("drops").throwFromPlayer(WATER_BUCKET,1)
            end
        end
    else
        -- A filled bucket ignores the water ray target and uses the solid face.
        if not hit.nx or hit.nx==0 and hit.ny==0 and hit.nz==0 then return false end
        if not Act.floodCell(hit.x+hit.nx,hit.y+hit.ny,hit.z+hit.nz,0) then return false end
        if not Act.creative then Inv.setHand(hand,{id=BUCKET,n=1}) end
    end
    Anim.swingItem(hand)
    return true
end

function Act.useItem(stack, d, hand)
    if isBucket(stack.id) then return useBucket(stack,hand) end
    if d.name=="snowball" then
        if require("snowballs").fire(P) then
            if not Act.creative then Inv.useOne(hand) end
            Anim.swingItem(hand)
            return true
        end
    elseif d.name == "glass_bottle" then
        -- Бутылка набирает воду, если взгляд упирается в воду (ItemGlassBottle).
        local ex, ey, ez = P.eye()
        local dx, dy, dz = P.lookDir()
        for i = 1, 50 do
            local t = i * 0.1
            local x, y, z = math.floor(ex + dx * t), math.floor(ey + dy * t), math.floor(ez + dz * t)
            local id = W.get(x, y, z)
            if id == 11 then
                Inv.useOne(hand)
                local potion = B.byName.potion.id
                if Inv.current(hand) then Inv.add(potion, 1) else Inv.setHand(hand,{id=potion,n=1}) end
                return true
            end
            if B.solid[id] then return end
        end
    elseif d.name == "empty_map" then
        -- Пустая карта — карта этого места (ItemEmptyMap.onItemRightClick).
        local n = require("map").create(P.pos.x, P.pos.z)
        Inv.useOne(hand)
        local s = {id = B.byName.filled_map.id, n = 1, wear = n}
        if Inv.current(hand) then
            for i = 1, Inv.SIZE do if not Inv.slots[i] then Inv.slots[i] = s; return true end end
            require("drops").spawnAtPlayer(s.id,1,s.wear)
        else
            Inv.setHand(hand,s)
        end
        return true
    end
end

Act.target = function() return target end

return Act
