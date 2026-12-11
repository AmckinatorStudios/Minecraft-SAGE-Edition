-- ---------------------------------------------------------------------------
-- player.lua — тело игрока в мире из клеток: ходьба, прыжок, присед, бег,
-- плавание, полёт; столкновения коробкой 0.6×1.8 с глухими клетками.
--
-- Столкновения — свои, по клеткам, а не физикой движка: мир — это таблица
-- чисел, и строить из неё коллайдеры на каждую правку дороже, чем проверить
-- десяток клеток вокруг коробки. Движение раскладывается по осям (сначала
-- Y, потом X, потом Z): так игрок скользит вдоль стены, а не застревает.
-- ---------------------------------------------------------------------------
local function createPlayer()
local W = require "world"
local B = require "blocks"
local FluidInteraction = require "fluidinteraction"

local P = {}

-- Коробка в приседе НЕ ниже (1.7.10): глаза опускаются на 0.08, тело — нет.
P.WIDTH, P.HEIGHT, P.EYE, P.EYE_SNEAK = 0.6, 1.8, 1.62, 1.54
P.pos = {x = 0.5, y = 80, z = 0.5}
P.vel = {x = 0, y = 0, z = 0}
P.yaw, P.pitch = 0, 0
P.onGround = false
P.flying = false
P.sneaking = false
P.sprinting = false
P.inWater = false
P.headInWater = false
P.air = FluidInteraction.AIR_TICKS
P.walkDist = 0          -- пройденный путь: им качается камера и шагают ноги
P.fallDistance = 0        -- накопленная высота падения (Entity.fallDistance)

local WATER_DRAG, WATER_SINK, SWIM_UP = 0.8, 0.02 * 20, 0.04 * 20
local STEP_HEIGHT, CONTACT_EPS = 0.5, 1e-4
local TICK = 1 / 20
local JUMP = 0.41999998688697815 * 20
local AIR_DRAG = 0.9800000190734863
local AIR_GRAVITY = 0.08 * 20
local accumulator = 0
local previous = {x = P.pos.x, y = P.pos.y, z = P.pos.z}
local previousEye, eyeDrop = P.EYE, 0
local sprintEdge, forwardEdge, jumpEdge = false, false, false

function P.resetFall()
    P.fallDistance = 0
end

function P.renderFraction()
    return math.min(1, accumulator / TICK)
end

function P.viewPosition()
    local k = P.renderFraction()
    local p = P.pos
    return previous.x + (p.x - previous.x) * k,
           previous.y + (p.y - previous.y) * k,
           previous.z + (p.z - previous.z) * k
end

local function eyeHeight()
    return P.EYE - eyeDrop
end

function P.viewEye()
    local x, y, z = P.viewPosition()
    return x, y + previousEye + (eyeHeight() - previousEye) * P.renderFraction(), z
end
-- Скорости Minecraft, блоков в секунду: шаг 4.317, бег 5.612, присед
-- 1.31, полёт 10.92.
local WALK, SPRINT, SNEAK, FLY = 4.317, 5.612, 1.31, 10.92
local LADDER_TICK = 0.15   -- предел скорости на лестнице, блоков за тик
-- Пересекает ли коробка игрока (ноги в x, y, z) коробки столкновения блоков
-- (bounds.lua: у кактуса — уже клетки, у факела и растений — никакой).
-- Клетки берутся и на одну ниже: коробка столкновения может торчать вверх
-- из своей клетки (забор у оригинала — 1.5 блока).
local Bounds = require "bounds"
local Fence = require "fence"
local Ladder, Trapdoor = require "ladder", require "trapdoor"
local function climbFace(x, y, z)
    local id = W.get(x,y,z)
    if Ladder.isLadder(id) then
        local face = W.meta(x,y,z)
        return Ladder.SUPPORT[face] and face or nil
    end
    if Trapdoor.isTrapdoor(id) then return Trapdoor.climbFace(x,y,z) end
end
local DOOR_ID = require("door").id()
local function collides(x, y, z, from)
    local h = P.WIDTH / 2
    local ax0, ax1, ay0, ay1, az0, az1 = x - h, x + h, y, y + P.HEIGHT, z - h, z + h
    local x0, x1 = math.floor(ax0), math.floor(ax1 - 1e-4)
    local y0, y1 = math.floor(ay0) - 1, math.floor(ay1 - 1e-4)
    local z0, z1 = math.floor(az0), math.floor(az1 - 1e-4)
    for by = y0, y1 do
        for bz = z0, z1 do
            for bx = x0, x1 do
                local id = W.get(bx, by, bz)
                if id ~= 0 then
                    local meta = W.meta(bx, by, bz)
                    if Bounds.overlaps(id, meta, bx, by, bz, ax0, ay0, az0, ax1, ay1, az1) then
                        -- Axis clipping only blocks entry into a shape.
                        -- A panel rotated onto the player is already inside
                        -- their AABB: let them step out, never into new solids.
                        if not (from and (id == DOOR_ID or Fence.isGate(id)) and Bounds.overlaps(id, meta, bx, by, bz,
                            from.x-h+CONTACT_EPS,from.y+CONTACT_EPS,from.z-h+CONTACT_EPS,
                            from.x+h-CONTACT_EPS,from.y+P.HEIGHT-CONTACT_EPS,from.z+h-CONTACT_EPS)) then return true end
                    end
                end
            end
        end
    end
    return false
end
P.collides = collides

-- The panel is one pixel thicker than a rung. When the head reaches
-- an aligned open hatch, slide just that pixel away from the mounting
-- wall before the vertical sweep; preserve the real panel collision.
local function clearHatchLip(p, dy, x, z, face)
    local top = p.y + P.HEIGHT
    local y = math.floor(top - CONTACT_EPS) + 1
    if top + dy <= y or not Trapdoor.isTrapdoor(W.get(x,y,z))
        or Trapdoor.climbFace(x,y,z) ~= face then return end
    local dir = Ladder.SUPPORT[face]
    local sx, sz = dir[1], dir[2]
    local distance = sx*(p.x - x - .5) + sz*(p.z - z - .5)
    local shift = distance - (.5 - Trapdoor.THICK - P.WIDTH / 2) + CONTACT_EPS
    if shift <= 0 or shift > Trapdoor.THICK - Ladder.THICK + 2*CONTACT_EPS then return end
    local nx,nz=p.x - sx*shift,p.z - sz*shift
    if not collides(nx,p.y,nz) and not collides(nx,p.y+dy,nz) then p.x,p.z=nx,nz end
end

-- Сдвиг по одной оси с остановкой у препятствия (шагами не больше 0.45,
-- чтобы на рывке кадра не проскочить клетку насквозь).
local function moveAxis(axis, d, guardEdge)
    local steps = math.max(1, math.ceil(math.abs(d) / 0.45))
    local step = d / steps
    for _ = 1, steps do
        local p = P.pos
        local nx, ny, nz = p.x, p.y, p.z
        if axis == "x" then nx = nx + step elseif axis == "y" then ny = ny + step else nz = nz + step end
        if collides(nx, ny, nz, p) then
            -- Упёрлись: доходим вплотную (Entity.moveEntity обрезает сдвиг по
            -- коробкам столкновения), а не стоим в зазоре до длины шага. Иначе
            -- игрок «приземлялся» в воздухе на десятые доли блока выше пола,
            -- падал снова — и падение засчитывалось дважды, а его высота
            -- выходила меньше настоящей.
            local lo, hi = 0, 1
            for _ = 1, 20 do
                local mid = (lo + hi) / 2
                local tx, ty, tz = p.x, p.y, p.z
                if axis == "x" then tx = tx + step * mid elseif axis == "y" then ty = ty + step * mid else tz = tz + step * mid end
                if collides(tx, ty, tz, p) then hi = mid else lo = mid end
            end
            local tx, ty, tz = p.x, p.y, p.z
            if axis == "x" then tx = tx + step * lo elseif axis == "y" then ty = ty + step * lo else tz = tz + step * lo end
            -- Пол и потолок коробок — на сетке 1/16: дотягиваем высоту до неё.
            local function snap(v) return math.floor(v * 16 + 0.5) / 16 end
            if axis == "y" and math.abs(snap(ty) - ty) < 1e-4 and not collides(tx, snap(ty), tz, p) then ty = snap(ty) end
            p.x, p.y, p.z = tx, ty, tz
            return false
        end
        -- Присед не даёт сойти с края: шаг, после которого под ногами пусто, отменяется.
        if guardEdge then
            if not collides(nx, ny - 0.6, nz) then return false end
        end
        p.x, p.y, p.z = nx, ny, nz
    end
    return true
end

function P.setFlying(on)
    P.flying=not not on
    P.vel.y=0
    P.resetFall()
    return P.flying
end

function P.spawnAt(x, y, z)
    P.sneaking, previousEye, eyeDrop = false, P.EYE, 0
    P.air, P.inWater, P.headInWater, P.waterTop = FluidInteraction.AIR_TICKS, false, false, 0
    P.pos.x, P.pos.y, P.pos.z = x, y, z
    P.vel.x, P.vel.y, P.vel.z = 0, 0, 0
    P.resetFall()
    P.onGround = false
    P.sprinting, P.sprintTimer = false, 0
    accumulator = 0
    sprintEdge, forwardEdge, jumpEdge = false, false, false
    -- Если точка внутри породы — вверх до воздуха.
    while collides(P.pos.x, P.pos.y, P.pos.z, P.pos) and P.pos.y < W.HEIGHT do P.pos.y = P.pos.y + 1 end
    previous.x, previous.y, previous.z = P.pos.x, P.pos.y, P.pos.z
end

local function sampleWater(x,y,z,wantCurrent)
    local half = P.WIDTH * .5
    -- Inset the player water box by a small skin. Do not require the
    -- centre of the player to enter the first cell before flow takes hold.
    local r = half - .001
    return FluidInteraction.sample(x-r,y+.001,z-r,x+r,y+P.HEIGHT-.001,z+r,wantCurrent)
end

local function updateWater(wantCurrent)
    local p = P.pos
    local fx,fy,fz
    P.inWater, P.waterTop, fx, fy, fz = sampleWater(p.x,p.y,p.z,wantCurrent)
    P.headInWater = FluidInteraction.point(p.x,p.y+eyeHeight(),p.z)
    return fx,fy,fz
end

function P.viewUnderwater()
    return FluidInteraction.point(P.viewEye())
end

-- input: forward, strafe (−1..1), jump, sneak, sprintPressed (нажали Ctrl
-- в этом кадре); dt — шаг.
--
-- Бег — как в Minecraft: Ctrl НАЖИМАЮТ, а не держат. Нажатие при движении
-- вперёд включает бег, и он держится сам, пока игрок идёт вперёд; сбивают его
-- остановка (отпустили «вперёд»), присед и упор в стену.
-- Возвращает высоту падения, если игрок только что приземлился (для урона).
function P.update(input, dt)
    local p, v = P.pos, P.vel
    P.sneaking = input.sneak and not P.flying
    -- 1.7.10 raises ySize to 0.2 while sneaking, then multiplies
    -- it by 0.4 on movement ticks (also decays on release).
    eyeDrop = P.sneaking and P.EYE - P.EYE_SNEAK or eyeDrop * 0.4
    local fx,fy,fz = updateWater(not P.flying)
    local swimming = P.inWater and not P.flying
    if swimming then
        local impulse = FluidInteraction.IMPULSE * 20
        v.x, v.y, v.z = v.x + fx * impulse, v.y + fy * impulse, v.z + fz * impulse
    end
    -- Бег (EntityPlayerSP.onLivingUpdate): двойное нажатие «вперёд» на земле
    -- (второе — за 7 тиков после первого) или «вперёд» при зажатом Ctrl.
    -- Нельзя, если сытость 6 и меньше (кроме полёта), при использовании
    -- предмета и в приседе (moveForward < 0.8); упёрся в стену — бег сбит.
    local Hud = require "hud"
    local using = require("anim").use ~= nil
    local fwd = input.forward > 0 and not P.sneaking and not using
    local canSprint = (not Hud.HUNGER or Hud.food > 6 or P.flying)
    P.sprintTimer = math.max(0, (P.sprintTimer or 0) - dt)
    if P.onGround and input.forwardPressed and fwd and not P.sprinting and canSprint then
        if P.sprintTimer <= 0 and not input.sprintDown then P.sprintTimer = 7 / 20
        else P.sprinting = true end
    end
    if not P.sprinting and fwd and canSprint and (input.sprintDown or input.sprintPressed) then P.sprinting = true end
    -- В воде не бегают (как в Minecraft 1.7): плывут шагом.
    if not fwd or not canSprint or (P.inWater and not P.flying) then P.sprinting = false end

    local speed = P.flying and FLY or (P.sneaking and SNEAK or (P.sprinting and SPRINT or WALK))
    if P.flying and P.sprinting then speed = speed * 2 end

    local sy, cy = math.sin(math.rad(P.yaw)), math.cos(math.rad(P.yaw))
    -- Вперёд — к −Z при yaw = 0 (так смотрит камера движка).
    local wx = -sy * input.forward + cy * input.strafe
    local wz = -cy * input.forward - sy * input.strafe
    local len = math.sqrt(wx * wx + wz * wz)
    if len > 1 then wx, wz = wx / len, wz / len end

    -- Разгон и торможение: на земле — резко, в воздухе — вяло (как и
    -- положено телу без опоры), в полёте — мягко.
    if swimming then
        -- At 20 Hz, horizontal acceleration is 0.02 blocks per tick
        -- before drag. Swimming and sinking use the same clock.
        v.x, v.z = v.x + wx * 0.02 * 20, v.z + wz * 0.02 * 20
    else
        -- Ice retains 0.98 * 0.91 of horizontal momentum each grounded tick.
        local ice = P.onGround and not P.flying and
            W.get(math.floor(p.x),math.floor(p.y-0.05),math.floor(p.z)) == B.byName.ice.id
        local accel = ice and ((1 - 0.98 * 0.91) * 20) or (P.onGround and 18 or (P.flying and 10 or 3.5))
        local k = math.min(1, accel * dt)
        v.x = v.x + (wx * speed - v.x) * k
        v.z = v.z + (wz * speed - v.z) * k
    end

    if P.flying then
        local vy = 0
        if input.jump then vy = vy + speed * 0.8 end
        if input.descend then vy = vy - speed * 0.8 end
        v.y = v.y + (vy - v.y) * math.min(1, 8 * dt)
    elseif swimming then
        if input.jump then v.y = v.y + SWIM_UP end
    else
        if math.abs(v.y) < 0.005 * 20 then v.y = 0 end
        if input.jump and P.onGround then
            v.y = JUMP
            -- Прыжок с разбега (EntityLivingBase.jump): +0.2 блока за тик по
            -- взгляду; усталость — 0.8 за такой прыжок, 0.2 за обычный.
            local Hud = require "hud"
            if P.sprinting then
                local yr = math.rad(P.yaw)
                v.x, v.z = v.x - math.sin(yr) * 0.2 * 20, v.z - math.cos(yr) * 0.2 * 20
                Hud.addExhaustion(0.8)
            else
                Hud.addExhaustion(0.2)
            end
        end
    end

    -- Лестница (EntityLivingBase.isOnLadder: клетка ног — лестница;
    -- moveEntityWithHeading): по горизонтали не быстрее 0.15 за тик, вниз —
    -- не быстрее 0.15 за тик, в приседе не съезжают, падение не копится.
    local cx, cy, cz = math.floor(p.x), math.floor(p.y), math.floor(p.z)
    local face
    if not P.flying and not swimming then
        face = climbFace(cx,cy,cz)
        if not face and v.y < 0 and p.y + v.y*dt < cy and Trapdoor.isTrapdoor(W.get(cx,cy-1,cz)) then
            face = Trapdoor.climbFace(cx,cy-1,cz)
        end
    end
    local ladder = face ~= nil
    P.onLadder = ladder
    if ladder then
        local lim = LADDER_TICK * 20
        v.x = math.max(-lim, math.min(lim, v.x))
        v.z = math.max(-lim, math.min(lim, v.z))
        v.y = math.max(v.y, -lim)
        if P.sneaking and v.y < 0 then v.y = 0 end
        P.fallDistance = 0
    end

    local wasGround = P.onGround
    local beforeY = p.y
    local beforeX, beforeZ = p.x, p.z
    local requestedY = v.y * dt
    if ladder and requestedY > 0 then
        -- A misaligned open panel is not a rung. Do not climb above the
        -- ladder under it using spare upward velocity from the last tick.
        if Trapdoor.isTrapdoor(W.get(cx,cy+1,cz)) and Trapdoor.climbFace(cx,cy+1,cz) ~= face then
            requestedY = math.min(requestedY, math.max(0, cy+1 - CONTACT_EPS - p.y))
        else
            clearHatchLip(p, requestedY, cx, cz, face)
        end
    end
    local yOk = moveAxis("y", requestedY)
    P.onGround = not yOk and requestedY < 0
    if not yOk then v.y = 0 end

    -- Compare normal movement with a single step around both horizontal
    -- axes. Rejecting a candidate never leaves its trial position behind.
    local baseX, baseY, baseZ = p.x, p.y, p.z
    local dx, dz = v.x * dt, v.z * dt
    local grounded = P.onGround or wasGround and requestedY<=0 and collides(baseX,baseY-1e-4,baseZ)
    local guard = grounded and P.sneaking and not P.flying and not swimming and not ladder
    local xOK = moveAxis("x", dx, guard)
    local zOK = moveAxis("z", dz, guard)
    if (not xOK or not zOK) and grounded and requestedY<=0 and not (P.flying or swimming or ladder) then
        local flatX, flatZ = p.x, p.z
        local flatDist = (flatX-baseX)^2 + (flatZ-baseZ)^2
        p.x,p.y,p.z = baseX,baseY,baseZ
        moveAxis("y", STEP_HEIGHT)
        local lift = p.y-baseY
        local stepX = moveAxis("x",dx,guard)
        local stepZ = moveAxis("z",dz,guard)
        local onStep = lift>1e-4 and not moveAxis("y",-lift-1e-4)
        local stepDist = (p.x-baseX)^2 + (p.z-baseZ)^2
        if onStep and p.y>baseY+1e-4 and stepDist>flatDist+1e-7 then
            xOK,zOK = stepX,stepZ
            P.onGround = true
        else
            p.x,p.y,p.z = flatX,baseY,flatZ
        end
    end
    if P.onGround and not collides(p.x,p.y-CONTACT_EPS,p.z) then P.onGround = false end

    -- Descend under normal gravity, without snapping the feet to the next tread.
    local movedY = p.y - beforeY
    local blocked = not xOK or not zOK
    if not xOK then v.x=0 end
    if not zOK then v.z=0 end
    P.blocked = blocked

    local wasFlying = P.flying
    if swimming then
        v.x, v.z = v.x * WATER_DRAG, v.z * WATER_DRAG
        v.y = v.y * WATER_DRAG - WATER_SINK
        -- EntityLivingBase's offset probe uses the pre-move Y, then
        -- gives a vertical kick only when the destination is clear and dry.
        if blocked then
            local tx,ty,tz=p.x+v.x*dt,beforeY+.6+v.y*dt,p.z+v.z*dt
            if not collides(tx,ty,tz) and not sampleWater(tx,ty,tz,false) then
                v.y=.3*20
            end
        end
    elseif not wasFlying then
        if ladder and blocked then v.y = 0.2 * 20 end
        v.y = (v.y - AIR_GRAVITY) * AIR_DRAG
    end
    if blocked and P.sprinting and not P.flying then P.sprinting = false end

    local dx, dz = p.x - beforeX, p.z - beforeZ
    -- Путь в приседе на земле не копится (Entity.moveEntity): нет шагов и
    -- покачивания — присед в оригинале бесшумный.
    if P.onGround and not P.sneaking then P.walkDist = P.walkDist + math.sqrt(dx * dx + dz * dz) end
    -- Усталость от пути (EntityPlayer.addMovementStat): в воде 0.015 на блок,
    -- на земле бегом 0.1, шагом 0.01.
    local moved = math.sqrt(dx * dx + dz * dz)
    if not P.flying and moved > 0 then
        local Hud = require "hud"
        if P.inWater then Hud.addExhaustion(0.015 * moved)
        elseif P.onGround then Hud.addExhaustion((P.sprinting and 0.1 or 0.01) * moved) end
    end

    -- As in Entity, the contact tick consumes accumulated airborne descent
    -- before assigning its clipped displacement. Water is checked after moving.
    updateWater()
    local enteredWater = P.inWater
    local reachedLadder = climbFace(math.floor(p.x), math.floor(p.y), math.floor(p.z)) ~= nil
    if wasFlying or swimming or enteredWater or ladder or reachedLadder then
        P.resetFall()
    elseif P.onGround then
        local distance = not wasGround and P.fallDistance or 0
        P.resetFall()
        if distance > 0 then return distance end
    elseif movedY < 0 then
        P.fallDistance = string.unpack("f", string.pack("f", P.fallDistance - movedY))
    end
end

-- Keep motion and landing at 20 Hz; render frames may arrive at any rate.
-- Deliver a landing before the next tick (damage can teleport on death).
function P.advance(input, dt, onLand, onStep)
    if dt <= 0 then return end
    sprintEdge = sprintEdge or input.sprintPressed == true
    forwardEdge = forwardEdge or input.forwardPressed == true
    jumpEdge = jumpEdge or input.jumpPressed == true
    accumulator = accumulator + dt
    while accumulator + 1e-9 >= TICK do
        accumulator = math.max(0, accumulator - TICK)
        local tick = {}
        for k, v in pairs(input) do tick[k] = v end
        tick.sprintPressed, tick.forwardPressed = sprintEdge, forwardEdge
        tick.jump = tick.jump or jumpEdge
        sprintEdge, forwardEdge, jumpEdge = false, false, false
        previous.x, previous.y, previous.z = P.pos.x, P.pos.y, P.pos.z
        previousEye = eyeHeight()
        local distance = P.update(tick, TICK)
        if distance and onLand then onLand(distance) end
        local drowned
        P.air,drowned = FluidInteraction.airTick(P.air,P.headInWater,P.headInWater and require("interact").creative)
        if drowned then
            if P.onDrown then P.onDrown(P.eye()) end
            require("hurt").attack("drown",2)
        end
        if onStep then onStep(P, P.pos.x - previous.x, P.pos.z - previous.z, P.pos.y - previous.y) end
        local p=P.pos
        if require("columnplants").touchingCactus(p.x,p.y,p.z,P.WIDTH,P.HEIGHT) then
            require("hurt").attack("cactus",1)
        end
    end
end

function P.eye()
    return P.pos.x, P.pos.y + eyeHeight(), P.pos.z
end

-- Обзор мышью. Договорённость движка (docs/scripting.md, GetMouseDelta):
-- dx > 0 — мышь вправо, dy > 0 — мышь ОТ СЕБЯ (вверх). Здесь: рыскание
-- растёт против часовой (вид сверху), наклон > 0 — взгляд вверх (lookDir().y
-- = sin(наклона)). Значит, мышь вправо — yaw уменьшается, мышь от себя —
-- pitch растёт. Раньше здесь стоял минус у dy — обзор был перевёрнут.
-- Самопроверка автопилота сверяет знаки (Auto.checkLook).
function P.look(dx, dy, sens)
    P.yaw = (P.yaw - dx * sens) % 360
    P.pitch = math.max(-89.9, math.min(89.9, P.pitch + dy * sens))
end

function P.lookDir()
    local yr, pr = math.rad(P.yaw), math.rad(P.pitch)
    return -math.sin(yr) * math.cos(pr), math.sin(pr), -math.cos(yr) * math.cos(pr)
end

-- Луч прицела — ЛУЧОМ ФИЗИКИ ДВИЖКА (Raycast) по коллайдерам блоков
-- (colliders.lua: полные кубы и коробки выбора неполных блоков; жидкости в
-- них нет — луч идёт сквозь воду). Клетка — по точке попадания, сдвинутой
-- внутрь на долю нормали; грань — нормаль. Коллайдер секции ещё не собран
-- (первые кадры, только что правленая секция) — цели нет до его сборки.
function P.raycast(maxDist)
    local ox, oy, oz = P.eye()
    local dx, dy, dz = P.lookDir()
    return P.raycastFrom(ox, oy, oz, dx, dy, dz, maxDist)
end

local Col = require "colliders"
function P.raycastFrom(ox, oy, oz, dx, dy, dz, maxDist)
    local hit = Raycast(Vec3(ox, oy, oz), Vec3(dx, dy, dz), maxDist, Col.TARGET)
    if not hit then return nil end
    local n, p = hit.normal, hit.point
    local function axis(v) return v > 0.5 and 1 or (v < -0.5 and -1 or 0) end
    local nx, ny, nz = axis(n.x), axis(n.y), axis(n.z)
    local x = math.floor(p.x - nx * 0.001)
    local y = math.floor(p.y - ny * 0.001)
    local z = math.floor(p.z - nz * 0.001)
    local id = W.get(x, y, z)
    if id == 0 then return nil end          -- блок убран, коллайдер пересоберётся
    local meta = W.meta(x, y, z)
    local box = Bounds.selected(id, meta, x, y, z)
    if not box then return nil end
    return {x = x, y = y, z = z, id = id, meta = meta, nx = nx, ny = ny, nz = nz, dist = hit.distance, box = box,
        hx=p.x, hy=p.y, hz=p.z}
end

-- Прежний луч — обход клеток (Amanatides–Woo): первая клетка, в которую можно
-- попасть (не воздух и не жидкость), и грань входа. Остался ЭТАЛОНОМ для
-- самопроверки луча движка (RAYCHECK): оба обязаны называть одну клетку.
function P.raycastGrid(maxDist, ox, oy, oz, dx, dy, dz, sourceLiquids)
    if not ox then
        ox, oy, oz = P.eye()
        dx, dy, dz = P.lookDir()
    end
    local x, y, z = math.floor(ox), math.floor(oy), math.floor(oz)
    local sx = dx > 0 and 1 or -1
    local sy = dy > 0 and 1 or -1
    local sz = dz > 0 and 1 or -1
    local function first(o, d, cell)
        if d == 0 then return math.huge end
        local edge = d > 0 and (cell + 1) or cell
        return (edge - o) / d
    end
    local tx, ty, tz = first(ox, dx, x), first(oy, dy, y), first(oz, dz, z)
    local ddx = dx ~= 0 and math.abs(1 / dx) or math.huge
    local ddy = dy ~= 0 and math.abs(1 / dy) or math.huge
    local ddz = dz ~= 0 and math.abs(1 / dz) or math.huge
    local nx, ny, nz = 0, 0, 0
    local t = 0
    while t <= maxDist do
        local id = W.get(x, y, z)
        if id ~= 0 then
            local meta = W.meta(x, y, z)
            local source = sourceLiquids and id == B.byName.water.id and (meta & 15) == 0
            local box = source and Bounds.FULL or Bounds.selected(id, meta, x, y, z)
            if box == Bounds.FULL then
                return {x = x, y = y, z = z, id = id, meta = meta, nx = nx, ny = ny, nz = nz, dist = t, box = box,
                        hx = ox+dx*t, hy = oy+dy*t, hz = oz+dz*t}
            elseif box then
                -- Неполный блок (факел, растение, кактус): попадание — только
                -- в его коробку выбора, грань — та, через которую луч вошёл.
                local tHit, fn
                local boxes = Bounds.pickBoxes(id,meta,x,y,z)
                for _,bb in ipairs(boxes) do
                    local h,n=Bounds.rayBox(bb,x,y,z,ox,oy,oz,dx,dy,dz,maxDist)
                    if h and (not tHit or h<tHit) then tHit,fn=h,n end
                end
                if tHit then
                    return {x = x, y = y, z = z, id = id, meta = meta, nx = fn[1], ny = fn[2], nz = fn[3],
                            dist = tHit, box = box, hx=ox+dx*tHit, hy=oy+dy*tHit, hz=oz+dz*tHit}
                end
            end
        end
        if tx < ty and tx < tz then
            x = x + sx; t = tx; tx = tx + ddx; nx, ny, nz = -sx, 0, 0
        elseif ty < tz then
            y = y + sy; t = ty; ty = ty + ddy; nx, ny, nz = 0, -sy, 0
        else
            z = z + sz; t = tz; tz = tz + ddz; nx, ny, nz = 0, 0, -sz
        end
    end
    return nil
end

-- Можно ли поставить блок в клетку: не внутрь игрока (растение и факел — можно).
function P.canPlace(x, y, z, id, meta)
    local h = P.WIDTH / 2
    local p = P.pos
    -- Мешает только коробка СТОЛКНОВЕНИЯ нового блока (World.canPlaceEntityOnSide).
    return not Bounds.overlaps(id, meta or 0, x, y, z, p.x - h, p.y, p.z - h, p.x + h, p.y + P.HEIGHT, p.z + h)
end

-- Самопроверка (--gencheck, строка SPRINTCHECK): двойное «вперёд» за 7 тиков
-- включает бег, одиночное — нет; Ctrl при «вперёд» — тоже; на голодной
-- сытости (6) бега нет; прыжок с разбега — толчок вперёд и усталость 0.8;
-- кремень из гравия — вместо гравия.
function P.sprintSelfCheck()
    local Hud = require "hud"
    local save = {x = P.pos.x, y = P.pos.y, z = P.pos.z, yaw = P.yaw, food = Hud.food, ex = Hud.exhaustion,
                  fly = P.flying, ground = P.onGround, vx = P.vel.x, vy = P.vel.y, vz = P.vel.z}
    local function reset()
        P.sprinting, P.sprintTimer, P.onGround, P.flying = false, 0, true, false
        P.vel.x, P.vel.y, P.vel.z = 0, 0, 0
        P.pos.y = 300                       -- в воздухе над миром: ничего не мешает
    end
    local function step(inp) inp.forward = inp.forward or 0; inp.strafe = 0; P.onGround = true; P.update(inp, 0.05) end
    reset(); Hud.food = 20
    step({forward = 1, forwardPressed = true})
    local single = not P.sprinting
    step({forward = 0}); step({forward = 1, forwardPressed = true})
    local double = P.sprinting
    reset()
    step({forward = 1, sprintDown = true})
    local ctrl = P.sprinting
    reset(); Hud.food = 6
    step({forward = 1, sprintDown = true})
    local hungry = not P.sprinting
    reset(); Hud.food = 20; Hud.exhaustion = 0; P.yaw = 0
    P.sprinting = true
    P.update({forward = 1, strafe = 0, jump = true, sprintDown = true}, 0.0001)
    local boost = P.vel.z < -3.5 and Hud.exhaustion >= 0.8 - 1e-6
    local Act = require "interact"
    local gravel = B.byName.gravel.id
    local flint = Act.harvestDrop(gravel, 0.05) == B.byName.flint.id and Act.harvestDrop(gravel, 0.5) == gravel
    P.pos.x, P.pos.y, P.pos.z, P.yaw = save.x, save.y, save.z, save.yaw
    Hud.food, Hud.exhaustion, P.flying, P.onGround = save.food, save.ex, save.fly, save.ground
    P.vel.x, P.vel.y, P.vel.z, P.sprinting = save.vx, save.vy, save.vz, false
    local ok = single and double and ctrl and hungry and boost and flint
    return string.format("SPRINTCHECK: %s одно_нажатие=%s двойное=%s ctrl=%s голод=%s разбег=%s кремень=%s",
        ok and "PASS" or "FAIL", tostring(single), tostring(double), tostring(ctrl), tostring(hungry),
        tostring(boost), tostring(flint))
end

return P
end
local P=createPlayer()
P.new=createPlayer
return P
