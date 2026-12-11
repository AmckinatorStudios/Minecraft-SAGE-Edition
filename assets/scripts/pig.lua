-- ---------------------------------------------------------------------------
-- pig.lua — свинья Minecraft 1.7.10 (EntityPig : EntityAnimal : EntityAgeable
-- : EntityCreature : EntityLiving : EntityLivingBase).
--
-- Здесь — тело: здоровье 10, скорость 0.25, размер 0.9 × 0.9 (поросёнок —
-- вдвое меньше), физика по игровым тикам в единицах оригинала (блоки за тик),
-- урон с неуязвимостью 20 тиков, отбрасывание, красная вспышка 10 тиков,
-- смерть с завалом на бок 20 тиков и облачком, дроп 1–3 свинины (жареной —
-- если горела), возраст (поросёнок растёт 24000 тиков), любовь, звуки,
-- сохранение. Задачи AI — в pigai.lua, модель — в pigmodel.lua.
--
-- Углы — как у оригинала: yaw 0 смотрит на +Z (наш поворот = 180 − yaw).
-- ---------------------------------------------------------------------------
local W = require "world"
local Fi = require "fluidinteraction"
local B = require "blocks"
local Bo = require "bounds"
local PM = require "pigmodel"

local Pig = {}
Pig.list = {}  -- full save list, never walked by the frame loop
local byChunk, awake = {}, {}

local function chunkKey(p)
    return W.ckey(math.floor(p.x)//16,math.floor(p.z)//16)
end

local function releasePresentation(p)
    if p.model then PM.destroy(p.model); p.model=nil end
    if p.shadow then require("shadows").destroy(p.shadow); p.shadow=nil end
    p.shadowSlot,p.shadowRefreshed=nil,nil
    if p.hitbox then
        Pig.byHitbox[p.hitbox.Id]=nil
        DestroyObject(p.hitbox)
        p.hitbox=nil
    end
end

local function setAwake(p,on)
    p.frozen=not on
    local i=p.awakeIndex
    if on and not i then
        i=#awake+1
        awake[i],p.awakeIndex=p,i
    elseif not on and i then
        local last=awake[#awake]
        awake[#awake]=nil
        if last~=p then awake[i],last.awakeIndex=last,i end
        p.awakeIndex=nil
        releasePresentation(p)
    end
end

local function removeMembership(p)
    local bucket=byChunk[p.chunkKey]
    if bucket then
        bucket[p]=nil
        if not next(bucket) then byChunk[p.chunkKey]=nil end
    end
end

local function indexPig(p)
    local k=chunkKey(p)
    if p.chunkKey~=k then
        removeMembership(p)
        local bucket=byChunk[k]
        if not bucket then bucket={};byChunk[k]=bucket end
        bucket[p],p.chunkKey=true,k
    end
    local c=W.chunks[k]
    setAwake(p,require("resident").present(c) or false)
end

function Pig.chunkResidency(cx,cz)
    local k=W.ckey(cx,cz)
    local bucket=byChunk[k]
    if not bucket then return end
    local c=W.chunks[k]
    local on=c and c.built and not c.hidden or false
    for p in pairs(bucket) do setAwake(p,on) end
end

function Pig.near(p,r)
    local out={}
    local fx,fz=p.x,p.z
    for x=math.floor(fx-r)//16,math.floor(fx+r)//16 do
        for z=math.floor(fz-r)//16,math.floor(fz+r)//16 do
            local bucket=byChunk[W.ckey(x,z)]
            if bucket then
                for other in pairs(bucket) do out[#out+1]=other end
            end
        end
    end
    return out
end

function Pig.activeCount() return #awake end

local TICK = 1 / 20
local acc = 0
local rnd = math.random

Pig.MAX_HEALTH = 10
Pig.SPEED = 0.25
Pig.WIDTH, Pig.HEIGHT = 0.9, 0.9

local function wrap(a)
    a = a % 360
    if a >= 180 then a = a - 360 end
    return a
end
Pig.wrap = wrap

-- --- Создание ---------------------------------------------------------------

function Pig.spawn(x, y, z, yaw, age)
    local p = {
        x = x, y = y, z = z, px = x, py = y, pz = z,
        mx = 0, my = 0, mz = 0,
        yaw = yaw or rnd() * 360, pitch = 0, headYaw = yaw or 0, body = yaw or 0,
        pyaw = 0, phead = 0, pbody = 0, ppitch = 0,
        health = Pig.MAX_HEALTH, age = age or 0, love = 0,
        hurtTime = 0, hurtResist = 0, lastDamage = 0, deathTime = 0, dead = false,
        swing = 0, amount = 0, pswing = 0, pamount = 0,
        onGround = false, inWater = false, collidedH = false, fall = 0, air = 300,
        stepDist = 0, nextStep = 1, livingSound = 0, entityAge = 0,
        forward = 0, strafe = 0, moveSpeed = 0, jumping = false,
        revenge = nil, revengeTimer = 0, burning = false, ticks = 0,
    }
    p.yaw = wrap(p.yaw)
    p.headYaw, p.body = p.yaw, p.yaw
    require("pigai").init(p)
    p.saveIndex=#Pig.list+1
    Pig.list[p.saveIndex]=p
    indexPig(p)
    return p
end

function Pig.isChild(p) return p.age < 0 end
function Pig.size(p)
    if p.age < 0 then return Pig.WIDTH * 0.5, Pig.HEIGHT * 0.5 end
    return Pig.WIDTH, Pig.HEIGHT
end
function Pig.eyeHeight(p) local _, h = Pig.size(p); return h * 0.85 end

function Pig.loaded(p)
    local c = W.chunk(math.floor(p.x) // 16, math.floor(p.z) // 16)
    return c ~= nil and c.lit == true
end

local function remove(i)
    local p=Pig.list[i]
    setAwake(p,false)
    removeMembership(p)
    releasePresentation(p)
    local last=Pig.list[#Pig.list]
    Pig.list[#Pig.list]=nil
    if last~=p then Pig.list[i],last.saveIndex=last,i end
    p.saveIndex=nil
end
Pig.remove = remove

-- --- Столкновения с миром (Entity.moveEntity) -------------------------------

local function blocked(x0, y0, z0, x1, y1, z1)
    for by = math.floor(y0) - 1, math.floor(y1) do
        for bz = math.floor(z0), math.floor(z1) do
            for bx = math.floor(x0), math.floor(x1) do
                local id = W.get(bx, by, bz)
                if id ~= 0 and Bo.overlaps(id, W.meta(bx, by, bz), bx, by, bz, x0, y0, z0, x1, y1, z1) then
                    return true
                end
            end
        end
    end
    return false
end
Pig.blocked = blocked

local function boxAt(p, x, y, z)
    local w, h = Pig.size(p)
    return x - w / 2, y, z - w / 2, x + w / 2, y + h, z + w / 2
end

-- Сдвиг по осям Y, X, Z (как у оригинала); упёрся — скорость по оси в 0.
-- Шаг на полблока вверх (stepHeight 0.5) при упоре на земле.
local function move(p, dx, dy, dz)
    local ox, oy, oz = p.x, p.y, p.z
    p.collidedH = false
    local wasGround = p.onGround
    p.onGround = false
    local function try(nx, ny, nz) return not blocked(boxAt(p, nx, ny, nz)) end
    -- Вертикаль — шагами не больше 0.4, чтобы падение не проскочило блок.
    local steps = math.max(1, math.ceil(math.abs(dy) / 0.4))
    for _ = 1, steps do
        local ny = p.y + dy / steps
        if try(p.x, ny, p.z) then p.y = ny
        else
            if dy < 0 then
                p.onGround = true
                -- Прижать к верху опоры.
                local fl = math.floor(p.y + 1e-6)
                if try(p.x, fl, p.z) then p.y = fl end
            end
            p.my = 0
            break
        end
    end
    local function horiz(axis, d)
        if d == 0 then return end
        local nx, nz = p.x, p.z
        if axis == "x" then nx = nx + d else nz = nz + d end
        if try(nx, p.y, nz) then p.x, p.z = nx, nz; return end
        -- stepHeight 0.5: на полблока выше — если там свободно.
        if (p.onGround or wasGround) and try(nx, p.y + 0.5, nz) and try(p.x, p.y + 0.5, p.z) then
            local sy = p.y + 0.5
            local fy = math.floor(sy)
            if try(nx, fy, nz) then sy = fy end
            p.x, p.z, p.y = nx, nz, sy
            return
        end
        p.collidedH = true
        if axis == "x" then p.mx = 0 else p.mz = 0 end
    end
    horiz("x", dx)
    horiz("z", dz)
    -- Шаги (Entity.moveEntity): путь ×0.6, звук на каждом целом.
    local mx, my, mz = p.x - ox, p.y - oy, p.z - oz
    if p.onGround and not p.inWater then
        p.stepDist = p.stepDist + math.sqrt(mx * mx + mz * mz) * 0.6
        if p.stepDist > p.nextStep then
            p.nextStep = math.floor(p.stepDist) + 1
            local below = W.get(math.floor(p.x), math.floor(p.y - 0.2), math.floor(p.z))
            if below ~= 0 then
                require("sounds").event("mob.pig.step", p.x, p.y, p.z, 0.15, 1.0)
            end
        end
    end
    -- Падение (updateFallState): копится, на земле — урон за всё выше 3.
    if p.onGround then
        -- Грядка под ногами (onFallenUpon): шанс вытоптать — высота − 0.5.
        if p.fall > 0 then
            require("crops").fallenUpon(math.floor(p.x), math.floor(p.y - 0.2), math.floor(p.z), p.fall)
        end
        if p.fall > 3 then Pig.damage(p, math.ceil(p.fall - 3), nil, "fall") end
        p.fall = 0
    elseif my < 0 then
        p.fall = p.fall - my
    end
end

-- moveFlying: прибавка скорости по взгляду (strafe, forward) с трением f.
local function moveFlying(p, strafe, forward, f)
    local s = strafe * strafe + forward * forward
    if s < 1e-4 then return end
    s = math.sqrt(s)
    if s < 1 then s = 1 end
    s = f / s
    strafe, forward = strafe * s, forward * s
    local r = math.rad(p.yaw)
    local sn, cs = math.sin(r), math.cos(r)
    p.mx = p.mx + strafe * cs - forward * sn
    p.mz = p.mz + forward * cs + strafe * sn
end

-- EntityLivingBase.moveEntityWithHeading.
local function physics(p)
    if p.inWater then
        local y0 = p.y
        moveFlying(p, p.strafe, p.forward, 0.02)
        move(p, p.mx, p.my, p.mz)
        p.mx, p.my, p.mz = p.mx * 0.8, p.my * 0.8, p.mz * 0.8
        p.my = p.my - 0.02
        -- Упёрся в берег — выпрыгнуть (isOffsetPositionInLiquid).
        if p.collidedH then
            local x0,y1,z0,x1,y2,z1=boxAt(p,p.x+p.mx,y0+.6+p.my,p.z+p.mz)
            if not blocked(x0,y1,z0,x1,y2,z1) and not Fi.sample(x0,y1,z0,x1,y2,z1,false) then p.my=.3 end
        end
    else
        local f4 = p.onGround and 0.6 * 0.91 or 0.91
        local f5 = 0.16277136 / (f4 * f4 * f4)
        local f = p.onGround and p.moveSpeed * f5 or 0.02
        moveFlying(p, p.strafe, p.forward, f)
        move(p, p.mx, p.my, p.mz)
        p.my = (p.my - 0.08) * 0.98
        p.mx, p.mz = p.mx * f4, p.mz * f4
    end
end

-- --- Урон, смерть -----------------------------------------------------------

-- EntityLivingBase.attackEntityFrom: неуязвимость 20 тиков (во второй
-- половине проходит только больший удар — разница), отбрасывание от
-- источника, вспышка 10 тиков, звук; от удара игрока — паника (месть).
-- src — {x, z, player = true} или nil (падение, утопление).
function Pig.damage(p, amount, src, kind)
    if p.dead or amount <= 0 then return false end
    -- EntityAnimal.attackEntityFrom: удар гасит любовь.
    p.love = 0
    local hit
    if p.hurtResist > 10 then
        if amount <= p.lastDamage then return false end
        hit = amount - p.lastDamage
        p.lastDamage = amount
        p.health = p.health - hit
    else
        p.lastDamage = amount
        p.hurtResist = 20
        p.health = p.health - amount
        p.hurtTime = 10
        if src then
            local dx, dz = src.x - p.x, src.z - p.z
            while dx * dx + dz * dz < 1e-4 do dx, dz = (rnd() - rnd()) * 0.01, (rnd() - rnd()) * 0.01 end
            Pig.knockBack(p, dx, dz)
        end
        if src and src.player then
            p.revenge, p.revengeTimer = src, p.ticks
        end
        if p.health > 0 then
            require("sounds").event("mob.pig.say", p.x, p.y, p.z, 1.0, Pig.pitch(p))
        end
    end
    if p.health <= 0 then Pig.die(p, src) end
    return true
end

-- knockBack: скорость пополам, от источника 0.4, вверх до 0.4.
function Pig.knockBack(p, dx, dz)
    local d = math.sqrt(dx * dx + dz * dz)
    p.mx, p.my, p.mz = p.mx / 2, p.my / 2, p.mz / 2
    p.mx, p.mz = p.mx - dx / d * 0.4, p.mz - dz / d * 0.4
    p.my = math.min(p.my + 0.4, 0.4)
end

-- Высота звука: (rand − rand)·0.2 + 1, у поросёнка ещё +0.5.
function Pig.pitch(p)
    return (rnd() - rnd()) * 0.2 + (p.age < 0 and 1.5 or 1.0)
end

-- onDeath: звук смерти; взрослый роняет 1–3 сырой (жареной — если горел)
-- свинины одной стопкой у ног; опыт 1–3 за убийство игроком.
function Pig.die(p, src)
    if p.dead then return end
    p.dead = true
    p.health = 0
    require("sounds").event("mob.pig.death", p.x, p.y, p.z, 1.0, Pig.pitch(p))
    if p.age >= 0 then
        local n = rnd(3)
        local id = p.burning and B.byName.porkchop_cooked.id or B.byName.porkchop_raw.id
        require("drops").spawn(id, n, p.x, p.y + 0.5, p.z)
        if src and src.player then require("experience").spawn(p.x,p.y+.25,p.z,1+rnd(0,2)) end
    end
end

-- --- Каждый тик ---------------------------------------------------------------

local function tick(p, P)
    p.ticks = p.ticks + 1
    p.px, p.py, p.pz = p.x, p.y, p.z
    p.pyaw, p.phead, p.pbody, p.ppitch = p.yaw, p.headYaw, p.body, p.pitch
    p.pswing, p.pamount = p.swing, p.amount

    if p.dead then
        -- onDeathUpdate: 20 тиков завала, затем облачко и удаление.
        p.deathTime = p.deathTime + 1
        if p.hurtTime > 0 then p.hurtTime = p.hurtTime - 1 end
        if p.deathTime >= 20 then
            Pig.poof(p)
            return false
        end
        physics(p)
        return true
    end

    if p.hurtTime > 0 then p.hurtTime = p.hurtTime - 1 end
    if p.hurtResist > 0 then p.hurtResist = p.hurtResist - 1 end
    -- Месть забывается через 100 тиков (getAITarget).
    if p.revenge and p.ticks - p.revengeTimer > 100 then p.revenge = nil end

    local x0,y0,z0,x1,y1,z1=boxAt(p,p.x,p.y,p.z)
    local _,fx,fy,fz
    p.inWater,_,fx,fy,fz=Fi.sample(x0,y0+.001,z0,x1,y1-.001,z1,true)
    if p.inWater then
        p.fall=0
        local push=Fi.IMPULSE
        p.mx,p.my,p.mz=p.mx+fx*push,p.my+fy*push,p.mz+fz*push
    end
    local drowned
    p.air,drowned=Fi.airTick(p.air,Fi.point(p.x,p.y+Pig.eyeHeight(p),p.z),false)
    if drowned then Pig.damage(p,2,nil,"drown") end

    -- Возраст (EntityAgeable): поросёнок растёт к 0, после размножения — 6000 вниз.
    if p.age < 0 then p.age = p.age + 1 elseif p.age > 0 then p.age = p.age - 1 end
    -- Любовь (EntityAnimal): только при возрасте 0, тает по тику, сердечки раз в 10.
    if p.age ~= 0 then p.love = 0 end
    if p.love > 0 then
        p.love = p.love - 1
        if p.love % 10 == 0 then Pig.heart(p) end
    end

    -- Звук жизни (onEntityUpdate): rand(1000) < счётчик — хрюк и −80.
    if rnd(0, 999) < p.livingSound then
        p.livingSound = -80
        require("sounds").event("mob.pig.say", p.x, p.y, p.z, 1.0, Pig.pitch(p))
    else
        p.livingSound = p.livingSound + 1
    end

    -- Не исчезают, но счётчик бездействия сбрасывается рядом с игроком (32 блока).
    p.entityAge = p.entityAge + 1
    if P then
        local dx, dy, dz = P.pos.x - p.x, P.pos.y - p.y, P.pos.z - p.z
        if dx * dx + dy * dy + dz * dz < 1024 then p.entityAge = 0 end
    end

    -- Задачи AI, навигация, взгляд, движение.
    require("pigai").tick(p, P)
    if p.jumping then
        if p.inWater then p.my = p.my + 0.04
        elseif p.onGround then p.my = 0.42 end
    end
    physics(p)
    require("pigai").body(p)

    -- Ноги (onUpdate): limbSwingAmount к min(путь·4, 1) на 0.4, swing += amount.
    local dx, dz = p.x - p.px, p.z - p.pz
    local f = math.sqrt(dx * dx + dz * dz) * 4
    if f > 1 then f = 1 end
    p.amount = p.amount + (f - p.amount) * 0.4
    p.swing = p.swing + p.amount
    return true
end

-- Столкновения существ (applyEntityCollision): расталкиваются на 0.05.
local function pushApart(P)
    -- Test pairs only in the same or neighboring chunk. A saved herd
    -- thousands of blocks away adds zero cost to the current simulation.
    for i,a in ipairs(awake) do
        if not a.dead then
            local wa,ha=Pig.size(a)
            for _,b in ipairs(Pig.near(a,1)) do
                if not b.dead and b.awakeIndex and b.awakeIndex>i then
                    local dx,dz=b.x-a.x,b.z-a.z
                    local wb=Pig.size(b)
                    local r=(wa+wb)/2
                    if math.abs(dx)<r and math.abs(dz)<r and math.abs(b.y-a.y)<ha then
                        local d = math.max(math.abs(dx), math.abs(dz))
                        if d >= 0.01 then
                            d = math.sqrt(d)
                            dx, dz = dx / d, dz / d
                            local k = math.min(1, 1 / d) * 0.05
                            a.mx, a.mz = a.mx - dx * k, a.mz - dz * k
                            b.mx, b.mz = b.mx + dx * k, b.mz + dz * k
                        end
                    end
                end
            end
            if P then
                local dx, dz = P.pos.x - a.x, P.pos.z - a.z
                local wa, ha = Pig.size(a)
                local r = (wa + P.WIDTH) / 2
                if math.abs(dx) < r and math.abs(dz) < r and P.pos.y < a.y + ha and P.pos.y + P.HEIGHT > a.y then
                    local d = math.max(math.abs(dx), math.abs(dz))
                    if d >= 0.01 then
                        d = math.sqrt(d)
                        dx, dz = dx / d, dz / d
                        local k = math.min(1, 1 / d) * 0.05
                        a.mx, a.mz = a.mx - dx * k, a.mz - dz * k
                        P.vel.x, P.vel.z = P.vel.x + dx * k * 20, P.vel.z + dz * k * 20
                    end
                end
            end
        end
    end
end

-- --- Частицы: сердечки любви и облачко смерти (particles.png) -----------------

-- Частицы движка (pfx.lua, виды «heart» и «explode»).
local function spawnFx(kind, x, y, z, vx, vy, vz)
    local Pf = require "pfx"
    if kind == "heart" then
        -- EntityHeartFX: значок 80, масштаб ×0.75·2, живёт 16 тиков.
        Pf.spawn("heart", {{x = x, y = y, z = z, vx = vx, vy = vy, vz = vz, life = 16,
                            size = (rnd() * 0.5 + 0.5) * 2 * 0.75 * 0.1 * 2}})
    else
        -- EntityExplodeFX: дымка 7…0, серая 0.7–1, 16/(rand·0.8 + 0.2) + 2 тиков.
        local g = rnd() * 0.3 + 0.7
        Pf.spawn("explode", {{x = x, y = y, z = z, vx = vx, vy = vy, vz = vz,
                              life = math.floor(16 / (rnd() * 0.8 + 0.2)) + 2,
                              size = (rnd() * 0.5 + 0.5) * 2 * 0.1 * 2, r = g, g = g, b = g}})
    end
end

function Pig.heart(p)
    local w, h = Pig.size(p)
    local g = function() return (rnd() + rnd() + rnd() - 1.5) * 0.02 end
    spawnFx("heart", p.x + (rnd() * w * 2 - w), p.y + 0.5 + rnd() * h, p.z + (rnd() * w * 2 - w), g(), g(), g())
end

-- Облачко смерти: 20 дымков в объёме тела.
function Pig.poof(p)
    local w, h = Pig.size(p)
    local g = function() return (rnd() + rnd() + rnd() - 1.5) * 0.02 end
    for _ = 1, 20 do
        spawnFx("explode", p.x + (rnd() * w * 2 - w), p.y + rnd() * h, p.z + (rnd() * w * 2 - w), g(), g(), g())
    end
end

-- --- Кадр -------------------------------------------------------------------

local function lerpAngle(a, b, t) return a + wrap(b - a) * t end

local function render(p, t, cx, cy, cz, time, slot)
    local x = p.px + (p.x - p.px) * t
    local y = p.py + (p.y - p.py) * t
    local z = p.pz + (p.z - p.pz) * t
    local body = lerpAngle(p.pbody, p.body, t)
    local head = lerpAngle(p.phead, p.headYaw, t)
    local Light = require "lightmap"
    local s, b = Light.levels(x, y + Pig.eyeHeight(p) * 0.66, z)
    local death = 0
    if p.dead then
        local f = math.sqrt(math.max(0, (p.deathTime + t - 1) / 20 * 1.6))
        death = math.min(f, 1) * 90
    end
    PM.pose(p.model, {
        x = x, y = y, z = z, yaw = 180 - body,
        -- Голова относительно тела: у оригинала yaw растёт по часовой, у нас — против.
        headYaw = -wrap(head - body), pitch = p.ppitch + (p.pitch - p.ppitch) * t,
        swing = p.pswing + (p.swing - p.pswing) * t, amount = p.pamount + (p.amount - p.pamount) * t,
        child = p.age < 0, death = death, hurt = p.hurtTime > 0 or p.dead, light = {s, b},
    })
    -- Тень (Render.doRenderShadow): 0.7, у поросёнка вдвое меньше.
    local Sh = require "shadows"
    -- Меш тени пересобирается, только если свинья или камера сдвинулись
    -- заметно: каждый кадр новый меш на каждую свинью стоил выгрузки в
    -- видеокарту на ровном месте.
    local dist2 = (x - cx)^2 + (y - cy)^2 + (z - cz)^2
    if dist2 >= 256 or not Sh.fancy then
        Sh.hide(p.shadow)
        p.shadowSlot, p.shadowRefreshed = nil, nil
        return
    end
    -- Stagger mesh uploads: camera movement used to rebuild all pig shadows
    -- on the same frame. Only the shadow decal ticks slower, not the model.
    local phase = math.floor(time * (dist2 < 64 and 30 or 15) + (slot * .618034) % 1)
    if phase ~= p.shadowSlot then
        p.shadowSlot = phase
        local sx,sy,sz,sd = math.floor(x*64),math.floor(y*64),math.floor(z*64),math.floor(dist2*.5)
        local child = p.age < 0
        if sx ~= p.shadowX or sy ~= p.shadowY or sz ~= p.shadowZ or sd ~= p.shadowDistance
            or child ~= p.shadowChild or not p.shadowRefreshed or time-p.shadowRefreshed > .35 then
            p.shadowX,p.shadowY,p.shadowZ,p.shadowDistance,p.shadowChild = sx,sy,sz,sd,child
            p.shadowRefreshed = time
            Sh.place(p.shadow, x, y, z, child and 0.35 or 0.7, 1.0, cx, cy, cz)
        end
    end
end

-- Хитбокс для луча прицела — тело ФИЗИКИ ДВИЖКА (кинематическая коробка в
-- слое MOB): удар и кормление ищет Raycast движка, а не свой перебор свиней.
-- Коробка — тело свиньи + 0.1 со всех сторон (collisionBorderSize 1.7.10).
Pig.byHitbox = {}
local function placeHitbox(p)
    if p.dead then
        if p.hitbox then Pig.byHitbox[p.hitbox.Id] = nil; DestroyObject(p.hitbox); p.hitbox = nil end
        return
    end
    local w, h = Pig.size(p)
    if not p.hitbox or p.hitboxChild ~= (p.age < 0) then
        if p.hitbox then Pig.byHitbox[p.hitbox.Id] = nil; DestroyObject(p.hitbox) end
        p.hitbox = SpawnObject("Pig Hitbox")
        p.hitboxChild = p.age < 0
        _G.physics.add_body(p.hitbox, {type = "kinematic", shape = "box", size = Vec3(w + 0.2, h + 0.2, w + 0.2),
                                    center = Vec3(0, h / 2, 0), layer = require("colliders").MOB})
        Pig.byHitbox[p.hitbox.Id] = p
        p.hitboxX = nil
    end
    if p.hitboxX ~= p.x or p.hitboxY ~= p.y or p.hitboxZ ~= p.z then
        p.hitbox.Transform.Position = Vec3(p.x, p.y, p.z)
        p.hitboxX, p.hitboxY, p.hitboxZ = p.x, p.y, p.z
    end
end

local renderTime = 0
function Pig.update(dt, P)
    renderTime = renderTime + dt
    acc = acc + dt
    local n = 0
    while not require("coop").guest() and acc >= TICK and n < 5 do
        acc, n = acc - TICK, n + 1
        local i = 1
        while i<=#awake do
            local p=awake[i]
            local target=require("coopgame").closestPlayer(p.x,p.y,p.z,P)
            if require("coopgame").withPlayer(target,function() return tick(p,target) end) then
                indexPig(p)
                if p.awakeIndex then i=i+1 end
            else
                remove(p.saveIndex)
            end
        end
        pushApart(P)
    end
    if n==5 then acc=0 end
    local t=require("coop").guest() and math.min(1,acc/.1) or acc/TICK
    local cx,cy,cz=require("shadows").camera()
    for slot,p in ipairs(awake) do
        if not p.model then
            p.model=PM.create()
            p.shadow=require("shadows").new("Pig Shadow")
        end
        render(p,p.ticks==0 and 1 or t,cx,cy,cz,renderTime,slot)
        placeHitbox(p)
    end
end

-- --- Игрок: удар и кормление ------------------------------------------------

-- Луч прицела по свиньям — Raycast ДВИЖКА по их хитбоксам (слой MOB):
-- ближайшая свинья и расстояние до неё.
function Pig.raycast(ox, oy, oz, dx, dy, dz, maxDist)
    local hit = Raycast(Vec3(ox, oy, oz), Vec3(dx, dy, dz), maxDist, require("colliders").MOB)
    -- A destroyed hitbox can remain in the physics broadphase until the next
    -- physics step, including an outline ray in the same frame it was removed.
    if not hit or not hit.object or not hit.object:Valid() then return nil end
    local p = Pig.byHitbox[hit.object.Id]
    if not p or p.dead then return nil end
    return p, hit.distance
end

-- Сила удара (SharedMonsterAttributes.attackDamage): рука 1; меч 4 + материал,
-- топор 3 + материал, кирка 2 + материал, лопата 1 + материал (+1 базовая).
local TOOL_BASE = {sword = 4, axe = 3, pickaxe = 2, shovel = 1}
function Pig.attackDamage(held)
    local d = held and B.byId[held.id]
    if d and d.tool and TOOL_BASE[d.tool] then return 1 + TOOL_BASE[d.tool] + ((d.tier or 1) - 1) end
    return 1
end

-- Удар игрока (attackTargetEntityWithCurrentItem): крит в падении ×1.5,
-- удар с разбега — ещё отбрасывание; меч тратит 1 прочности, инструмент — 2.
function Pig.attack(p, P, held)
    local dmg = Pig.attackDamage(held)
    local crit = not P.onGround and P.vel.y < 0 and not P.inWater and not P.onLadder and not P.flying
    if crit then dmg = dmg * 1.5 end
    local hit = Pig.damage(p, dmg, {x = P.pos.x, z = P.pos.z, player = true})
    if hit and P.sprinting then
        local r = math.rad(180 - P.yaw)
        p.mx, p.my, p.mz = p.mx - math.sin(r) * 0.5, p.my + 0.1, p.mz + math.cos(r) * 0.5
        P.sprinting = false
    end
    local Hud = require "hud"
    Hud.addExhaustion(0.3)
    local d = held and B.byId[held.id]
    if hit and d and d.tool and d.tool ~= "hoe" then
        local Inv = require "inventory"
        Inv.wearTool()
        if d.tool ~= "sword" then Inv.wearTool() end
    end
    return hit
end

-- ПКМ по свинье (EntityAnimal.interact): морковь взрослой с возрастом 0 не
-- в любви — любовь 600 тиков, сердечки, морковь тратится. true — съедено.
function Pig.interact(p, held)
    if p.dead or not held or held.id ~= B.byName.carrot.id then return false end
    if p.age ~= 0 or p.love > 0 then return false end
    p.love = 600
    for _ = 1, 7 do Pig.heart(p) end
    return true
end

-- --- Сохранение -------------------------------------------------------------

function Pig.serialize()
    local out = {}
    for _, p in ipairs(Pig.list) do
        if not p.dead then
            out[#out + 1] = {x = p.x, y = p.y, z = p.z, yaw = p.yaw, head = p.headYaw, pitch = p.pitch, body = p.body,
                             health = p.health, age = p.age, love = p.love, mx = p.mx, my = p.my, mz = p.mz,
                             air = p.air, fall = p.fall}
        end
    end
    return out
end

function Pig.clear()
    while #Pig.list > 0 do remove(#Pig.list) end
end

function Pig.load(data)
    Pig.clear()
    if type(data) ~= "table" then return end
    for _, d in pairs(data) do
        local p = Pig.spawn(d.x, d.y, d.z, d.yaw, d.age or 0)
        p.headYaw, p.pitch, p.body = d.head or p.yaw, d.pitch or 0, d.body or p.yaw
        p.health, p.love = d.health or Pig.MAX_HEALTH, d.love or 0
        p.mx, p.my, p.mz, p.air, p.fall = d.mx or 0, d.my or 0, d.mz or 0, d.air or 300, d.fall or 0
        p.px, p.py, p.pz, p.pyaw, p.phead, p.pbody = p.x, p.y, p.z, p.yaw, p.headYaw, p.body
    end
end

-- --- Появление при создании мира (SpawnerAnimals.performWorldGenSpawning) ------

-- Биомы без животных: океан, пляж, пустыня (как у 1.7.10).
local function biomeAllows(x, z)
    local h, b = require("gen").column(x, z)
    if b == "desert" then return false end
    if h < W.SEA - 3 or (h <= W.SEA + 1 and h >= W.SEA - 3) then return false end
    return true
end

-- Клетка (x, y, z) годится существу (canCreatureTypeSpawnAtLocation): под ногами
-- глухой блок не из бедрока, в клетке и над ней — не твёрдое и не жидкость.
local function spawnable(x, y, z)
    local below = W.get(x, y - 1, z)
    if not B.opaque[below] or below == B.byName.bedrock.id then return false end
    for dy = 0, 1 do
        local id = W.get(x, y + dy, z)
        if B.solid[id] or B.drawKind[id] == 4 or B.opaque[id] then return false end
    end
    return true
end

-- Верх: первый сверху твёрдый или жидкий блок, клетка над ним (getTopSolidOrLiquidBlock).
local function topY(x, z)
    for y = W.HEIGHT - 2, 1, -1 do
        local id = W.get(x, y, z)
        if id ~= 0 and (B.solid[id] or B.drawKind[id] == 4) and not B.isLeaves[id] then return y + 1 end
    end
    return nil
end

-- Участок (cx, cz) впервые построен: пока rand < 0.1 (getSpawningChance), группа.
-- Из списка существ биома (овца 12, свинья 10, курица 10, корова 8) в игре
-- есть только свинья — группа выбирается с её долей 10/40, иначе пропускается.
-- Группа — 4 свиньи у случайной точки участка со сдвигами rand(5) − rand(5).
Pig.spawnedChunks = {}
function Pig.chunkReady(cx, cz)
    if require("coop").guest() then return end
    local key = cx .. "," .. cz
    if Pig.spawnedChunks[key] then return 0 end
    Pig.spawnedChunks[key] = true
    local x0, z0 = cx * 16, cz * 16
    if not biomeAllows(x0 + 8, z0 + 8) then return 0 end
    local made = 0
    while rnd() < 0.1 do
        if rnd(1, 40) <= 10 then
            local x, z = x0 + rnd(0, 15), z0 + rnd(0, 15)
            local sx, sz = x, z
            for _ = 1, 4 do
                local ok = false
                for _ = 1, 4 do
                    if ok then break end
                    local y = topY(x, z)
                    if y and spawnable(x, y, z) then
                        Pig.spawn(x + 0.5, y, z + 0.5, rnd() * 360, 0)
                        made = made + 1
                        ok = true
                    end
                    x, z = x + rnd(0, 4) - rnd(0, 4), z + rnd(0, 4) - rnd(0, 4)
                    local guard = 0
                    while (x < x0 or x >= x0 + 16 or z < z0 or z >= z0 + 16) and guard < 20 do
                        x, z = sx + rnd(0, 4) - rnd(0, 4), sz + rnd(0, 4) - rnd(0, 4)
                        guard = guard + 1
                    end
                end
            end
        end
    end
    return made
end

function Pig.saveChunks()
    local out = {}
    for k in pairs(Pig.spawnedChunks) do out[#out + 1] = k end
    return out
end
function Pig.loadChunks(list)
    Pig.spawnedChunks = {}
    if type(list) ~= "table" then return end
    for _, k in pairs(list) do Pig.spawnedChunks[k] = true end
end

Pig.tick = tick
local netSerial=0
local netFields={"x","y","z","yaw","headYaw","pitch","body","age","health","amount","swing","ticks","dead","deathTime","hurtTime","onGround"}
function Pig.netState()
    local out={}
    for _,p in ipairs(Pig.list) do
        if not p.networkId then netSerial=netSerial+1;p.networkId=netSerial end
        if p.awakeIndex then
            if #out>=128 then break end
            local s={id=p.networkId};for _,k in ipairs(netFields) do s[k]=p[k] end
            out[#out+1]=s
        end
    end
    return out
end
function Pig.netSync(states,keep)
    local byId,seen={},{}
    for _,p in ipairs(Pig.list) do if p.networkId then byId[p.networkId]=p end end
    for _,s in ipairs(states) do
        local p=byId[s.id] or Pig.spawn(s.x,s.y,s.z,s.yaw,s.age)
        p.networkId=s.id;p.px,p.py,p.pz,p.pyaw,p.phead,p.pbody=p.x,p.y,p.z,p.yaw,p.headYaw,p.body
        p.pswing,p.pamount=p.swing,p.amount
        for _,k in ipairs(netFields) do p[k]=s[k] end
        seen[p]=true;indexPig(p)
    end
    for i=#Pig.list,1,-1 do if not keep and not seen[Pig.list[i]] then remove(i) end end
    acc=0
end
function Pig.netRemove(id)
    -- Preserve live objects without reapplying serialized fields.
    local target
    for _,e in ipairs(Pig.list) do if e.networkId==id then target=e;break end end
    if not target then return end
    for i=#Pig.list,1,-1 do if Pig.list[i]==target then remove(i);break end end
end
return Pig
