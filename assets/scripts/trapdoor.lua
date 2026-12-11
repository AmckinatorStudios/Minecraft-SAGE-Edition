-- ---------------------------------------------------------------------------
-- trapdoor.lua — деревянный люк Minecraft 1.7.10 (BlockTrapDoor).
--
-- Метаданные: биты 0–1 — сторона петель (0 — опора по +Z, 1 — по −Z,
-- 2 — по +X, 3 — по −X), бит 2 — открыт, бит 3 — висит в верхней половине
-- клетки. Коробка (func_150117_e) — плита 3/16: закрытый люк лежит внизу
-- или вверху клетки, открытый стоит у опоры. Она же столкновение, выбор и
-- геометрия (mesher.lua — стандартная коробка с одной картинкой).
--
-- Ставится только на боковую грань блока (canPlaceBlockOnSide: не на верх и
-- не на низ), опора — глухой куб за ним; клик по верхней половине грани —
-- люк вверху клетки (onBlockPlaced: hitY > 0.5). ПКМ открывает и закрывает
-- (onBlockActivated: meta ^ 4) со звуком двери. Опору убрали — люк падает
-- предметом (onNeighborBlockChange).
-- ---------------------------------------------------------------------------
local W = require "world"
local B = require "blocks"

local T = {}

local F = 0.1875
T.THICK = F
-- Клетка опоры по направлению (dx, dz от люка).
local SUPPORT = {[0] = {0, 1}, [1] = {0, -1}, [2] = {1, 0}, [3] = {-1, 0}}

local function trapId() return B.byName.trapdoor.id end
function T.isTrapdoor(id) return id == trapId() end
T.id = trapId

-- A vertical panel is climbable only when its hinges face the same
-- backing wall as the ladder immediately beneath it.
function T.climbFace(x, y, z)
    local meta = W.meta(x, y, z)
    if meta & 4 == 0 or W.get(x, y-1, z) ~= B.byName.ladder.id then return nil end
    local face = (meta & 3) + 2
    if W.meta(x, y-1, z) == face then return face end
end

-- func_150117_e: коробка по метаданным.
function T.box(meta)
    local b
    if (meta & 8) ~= 0 then b = {0, 1 - F, 0, 1, 1, 1} else b = {0, 0, 0, 1, F, 1} end
    if (meta & 4) ~= 0 then
        local j = meta & 3
        if j == 0 then b = {0, 0, 1 - F, 1, 1, 1}
        elseif j == 1 then b = {0, 0, 0, 1, 1, F}
        elseif j == 2 then b = {1 - F, 0, 0, 1, 1, 1}
        else b = {0, 0, 0, F, 1, 1} end
    end
    return b
end

-- Держит ли блок люк (func_150119_a: глухой куб; у оригинала ещё светокамень,
-- плиты и ступени — их в игре нет).
local function holds(id)
    local block = B.byId[id]
    return B.opaque[id] == true or (block and (block.name == "glowstone" or block.shape == "slab" or block.shape == "stairs"))
end

-- onBlockPlaced: метаданные по стороне оригинала side (2..5 — грань клика
-- −Z, +Z, −X, +X) и высоте попадания hitY (0..1 в клетке). nil — нельзя:
-- верх и низ блока люк не принимают, опора должна держать.
function T.metaFor(x, y, z, side, hitY)
    if side < 2 or side > 5 then return nil end
    local j = side - 2
    local s = SUPPORT[j]
    if not holds(W.get(x + s[1], y, z + s[2])) then return nil end
    if hitY > 0.5 then j = j | 8 end
    return j
end

function T.supported(x, y, z, meta)
    local s = SUPPORT[meta & 3]
    return holds(W.get(x + s[1], y, z + s[2]))
end

-- ПКМ: открыть или закрыть, звук — один раз на переключение. true — открыт.
function T.toggle(setBlock, x, y, z)
    local m = W.meta(x, y, z) ~ 4
    setBlock(x, y, z, trapId(), m)
    local open = (m & 4) ~= 0
    require("door").sound(open, x, y, z)
    return open
end

-- Соседи клетки (x, y, z) поменялись: люки, державшиеся за неё, падают предметом.
function T.checkAround(setBlock, x, y, z)
    local id = trapId()
    for j, s in pairs(SUPPORT) do
        local tx, tz = x - s[1], z - s[2]
        if W.get(tx, y, tz) == id and (W.meta(tx, y, tz) & 3) == j and not T.supported(tx, y, tz, j) then
            setBlock(tx, y, tz, 0)
            require("drops").spawn(id, 1, tx + 0.5, y + 0.5, tz + 0.5)
        end
    end
end

-- Самопроверка (--gencheck, строка TRAPDOORCHECK): постановка на боковую
-- грань внизу и вверху, не на верх блока, коробки закрытого и открытого,
-- переключение, падение без опоры.
function T.selfCheck()
    local Act = require "interact"
    local set = Act.setBlock
    local Pn = require("player").pos
    local x, z = math.floor(Pn.x) + 6, math.floor(Pn.z) - 6
    local y = W.surface(x, z) + 2
    for yy = y - 1, y + 2 do for dx = -1, 1 do for dz = -1, 2 do W.setId(x + dx, yy, z + dz, 0) end end end
    set(x, y, z + 1, B.byName.stone.id)                  -- стена с юга (+Z)
    -- Клик по северной грани стены (сторона 2) — люк в (x, y, z), петли к +Z.
    local low = T.metaFor(x, y, z, 2, 0.3)
    local high = T.metaFor(x, y, z, 2, 0.8)
    local noTop = T.metaFor(x, y, z, 1, 0.5) == nil and T.metaFor(x, y + 2, z, 2, 0.3) == nil
    local metaOk = low == 0 and high == 8 and noTop
    local C, Bo, P = require "chunks", require "bounds", require "player"
    local idx = (x & 15) + 16*(z & 15) + 256*y
    local ed = W.ckey(x // 16, z // 16)
    local function recorded(meta)
        return C.edits[ed] and C.edits[ed][idx] == (trapId() | (meta << 10))
    end
    local sideOk = true
    for side=2,5 do
        local dir=SUPPORT[side-2]
        set(x+dir[1],y,z+dir[2],B.byName.stone.id)
        sideOk=sideOk and T.metaFor(x,y,z,side,.25)==side-2 and T.metaFor(x,y,z,side,.75)==((side-2)|8)
    end
    set(x, y, z, trapId(), low)
    local closed = T.box(W.meta(x, y, z))
    local closedOk = closed[2] == 0 and closed[5] == F and closed[4] == 1
    local above = P.raycastGrid(1.8,x+.5,y+.85,z+.5,0,-1,0)
    local didOpen = T.toggle(set, x, y, z)
    local opened = T.box(W.meta(x, y, z))
    local openOk = (W.meta(x, y, z) & 4) ~= 0 and opened[3] == 1 - F and opened[6] == 1 and opened[5] == 1
    local openRay = P.raycastGrid(.85,x+.5,y+.85,z+.5,0,-1,0)
    local openSave = recorded(low|4)
    local didClose = T.toggle(set, x, y, z) == false
    local closedSave = recorded(low)
    local selection=Bo.selected(trapId(),W.meta(x,y,z),x,y,z)
    local shapeOk = above and above.id==trapId() and above.ny==1 and openRay==nil and selection[5]==F
    local hb = T.box(8)
    local highOk = hb[2] == 1 - F and hb[5] == 1
    set(x, y, z + 1, 0)
    T.checkAround(set, x, y, z + 1)
    local dropped = W.get(x, y, z) == 0
    -- Рецепты: 6 досок двумя столбцами по три — 3 двери, двумя рядами по
    -- три — 2 люка; дверь ставится ПКМ (не «использование» предмета).
    local R = require "crafting"
    local P = {id = B.byName.planks.id, n = 1}
    local door = R.match({P, P, nil, P, P, nil, P, P, nil}, {size = 3})
    local trap = R.match({P, P, P, P, P, P, nil, nil, nil}, {size = 3})
    local recipes = door and door.out == B.byName.wooden_door.id and door.n == 3
        and trap and trap.out == trapId() and trap.n == 2
    local placeable = not Act.isUseItem(B.byName.wooden_door) and Act.isUseItem(B.byName.bow)
    local ok = metaOk and sideOk and closedOk and openOk and highOk and dropped and recipes and placeable
        and openSave and closedSave and didOpen and didClose and shapeOk
    return string.format("TRAPDOORCHECK: %s ориентация=%s закрыт=%s открыт=%s вверху=%s падает=%s рецепты=%s дверь_ставится=%s",
        ok and "PASS" or "FAIL", tostring(metaOk), tostring(closedOk), tostring(openOk), tostring(highOk),
        tostring(dropped), tostring(recipes), tostring(placeable))
        .. " all_sides="..tostring(sideOk).." saved="..tostring(openSave and closedSave).." outline="..tostring(shapeOk)
end

-- Exercise the actual fixed-tick controller against an isolated shaft.
-- Do not leave a test structure in the user's world.
function T.climbSelfCheck()
    local P, L, Hud = require "player", require "ladder", require "hud"
    local get, meta = W.get, W.meta
    local p, v = P.pos, P.vel
    local snapshot = {p.x,p.y,p.z,v.x,v.y,v.z,P.yaw,P.pitch,P.onGround,P.flying,
        P.sprinting,P.sneaking,P.fallDistance,P.walkDist,P.sprintTimer,P.onLadder,Hud.food,Hud.exhaustion}
    local cells = {}
    local function key(x,y,z) return (x*4096 + y)*4096 + z end
    local function put(x,y,z,id,m) cells[key(x,y,z)] = id | ((m or 0)<<10) end
    W.get=function(x,y,z) return (cells[key(x,y,z)] or 0) & 1023 end
    W.meta=function(x,y,z) return (cells[key(x,y,z)] or 0) >> 10 end
    local function check()
        local stone, ladder, panel = B.byName.stone.id, B.byName.ladder.id, T.id()
        local yaws = {[2]=180,[3]=0,[4]=270,[5]=90}
        local function fixture(face, panelMeta)
            cells={}
            local side=L.SUPPORT[face]
            for y=70,73 do put(side[1],y,side[2],stone) end
            put(0,69,0,stone)
            for y=70,72 do put(0,y,0,ladder,face) end
            put(0,73,0,panel,panelMeta)
            return side
        end
        local function spawn(x,y,z,face)
            P.flying=false; P.spawnAt(x,y,z); P.yaw,P.pitch=yaws[face],0
            Hud.food,Hud.exhaustion=20,0
        end
        local climb={forward=1,strafe=0}
        local idle={forward=0,strafe=0}
        local function pass(face,m)
            local side=fixture(face,m)
            spawn(.5+side[1]*.07,70.02,.5+side[2]*.07,face)
            for _=1,45 do P.advance(climb,.05,function() end) end
            return P.pos.y
        end
        for face=2,5 do
            for top=0,8,8 do
                local orient=face-2
                local tag=" face="..face.." top="..top
                assert(pass(face, orient|top|4)>=74,"cannot climb open hatch"..tag.." y="..P.pos.y)
                for other=0,3 do
                    if other~=orient then assert(pass(face, other|top|4)<73,"wrong hinges allow climb"..tag) end
                end
                assert(pass(face, orient|top)<73,"can climb closed hatch"..tag)
                fixture(face,orient|top|4)
                spawn(.5,74.05,.5,face)
                local drop,hit=0,0
                for _=1,26 do
                    P.advance(idle,.05,function(d) if d>3 then hit=hit+1 end end,
                        function(_,_,_,dy) drop=math.max(drop,-dy) end)
                end
                assert(P.pos.y<72.9 and hit==0 and drop<=.151,"descent skips hatch"..tag.." drop="..drop)
                fixture(face,orient|top)
                local surface=top==8 and 74 or 73+T.THICK
                spawn(.5,surface+.04,.5,face)
                for _=1,18 do P.advance(idle,.05,function() end) end
                assert(P.onGround and math.abs(P.pos.y-surface)<.001,"closed panel not solid"..tag)
            end
        end
        return "8 orientations/heights, 24 mismatches, climb/descent, solid closed"
    end
    local ok,result = pcall(check)
    W.get,W.meta=get,meta
    P.spawnAt(snapshot[1],snapshot[2],snapshot[3])
    v.x,v.y,v.z=snapshot[4],snapshot[5],snapshot[6]
    P.yaw,P.pitch,P.onGround,P.flying,P.sprinting,P.sneaking=snapshot[7],snapshot[8],snapshot[9],snapshot[10],snapshot[11],snapshot[12]
    P.fallDistance,P.walkDist,P.sprintTimer,P.onLadder,Hud.food,Hud.exhaustion=snapshot[13],snapshot[14],snapshot[15],snapshot[16],snapshot[17],snapshot[18]
    return "HATCHCLIMBCHECK: "..(ok and "PASS " or "FAIL ")..tostring(result)
end

return T
