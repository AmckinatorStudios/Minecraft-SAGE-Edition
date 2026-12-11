-- ---------------------------------------------------------------------------
-- sounds.lua — звуки блоков, как в Minecraft 1.7.10.
--
-- У каждого блока — материал звука (soundType): stone, wood, gravel, grass,
-- sand, snow, cloth. Файлы — assets/sounds/step/<материал>N.ogg (шаги и удары
-- при добыче) и assets/sounds/dig/<материал>N.ogg (поломка и установка);
-- вариант берётся случайно, как в Minecraft.
--
-- Громкость и высота — правила 1.7.10 (у всех материалов громкость 1, тон 1,
-- у металла тон 1.5):
--   удар при добыче (каждые 4 тика, с позиции блока) — step, (v + 1) / 8, p * 0.5
--   поломка блока                                      — dig,  (v + 1) / 2, p * 0.8
--   установка блока                                    — dig,  (v + 1) / 2, p * 0.8
--   шаг                                                — step, v * 0.15,    p
-- ---------------------------------------------------------------------------
local B = require "blocks"

local S = {}

-- Позиционный звук, слышный как в 1.7.10: SoundManager (paulscode) затухает
-- ЛИНЕЙНО до 16 блоков × max(громкость, 1) и дальше молчит. Без дальности
-- движок затухал до 40 блоков и дальше держал хвост громкости — хрюканье
-- всех свиней загруженного мира слышалось всегда, где бы они ни были.
function S.play3d(path, pos, vol, pitch, cat)
    vol = vol or 1
    PlaySound3D(path, pos, vol, pitch or 1, cat, 16 * math.max(vol, 1))
end

local VARIANTS = {
    step = {stone = 6, wood = 6, gravel = 4, grass = 6, sand = 5, snow = 4, cloth = 4},
    dig  = {stone = 4, wood = 4, gravel = 4, grass = 4, sand = 4, snow = 4, cloth = 4},
}

-- Материал звука блока (как Block.stepSound в 1.7.10). Чего нет в таблице —
-- камень. Земля в Minecraft звучит гравием — это не опечатка.
local KIND = {
    grass = "grass", grass_path = "grass", leaves = "grass", birch_leaves = "grass", tallgrass = "grass",
    rose = "grass", dandelion = "grass",
    dirt = "gravel", gravel = "gravel", clay = "gravel", farmland = "gravel", wheat_crop = "grass",
    sand = "sand",
    snow = "snow", snow_layer = "snow",
    planks = "wood", log = "wood", birch_log = "wood", birch_planks = "wood",
    crafting_table = "wood", bookshelf = "wood", pumpkin = "wood", torch = "wood", chest = "wood",
    wool = "cloth", red_wool = "cloth", blue_wool = "cloth", yellow_wool = "cloth",
    green_wool = "cloth", cactus = "cloth",
}
-- Металл — звуки камня тоном выше (soundTypeMetal).
local PITCH = {iron_block = 1.5, gold_block = 1.5, diamond_block = 1.5}

local function info(id)
    local d = B.byId[id]
    if not d or id == 0 or B.drawKind[id] == 4 then return nil end
    local n=d.base or d.name
    return KIND[n] or "stone", PITCH[n] or 1.0
end

local function file(group, kind)
    local n = VARIANTS[group][kind] or 1
    return string.format("assets/sounds/%s/%s%d.ogg", group, kind, math.random(n))
end

-- Сколько раз прозвучал каждый вид — для проверки автопилотом.
S.count = {hit = 0, dig = 0, step = 0}

local function at(x, y, z) return Vec3(x + 0.5, y + 0.5, z + 0.5) end

-- Удар по блоку при добыче (каждые 4 тика, пока держат кнопку).
function S.hit(id, x, y, z)
    local kind, pitch = info(id)
    if kind then
        S.play3d(file("step", kind), at(x, y, z), (1 + 1) / 8, pitch * 0.5, "block")
        S.count.hit = S.count.hit + 1
    end
end

-- Блок разрушен.
function S.dig(id, x, y, z)
    local kind, pitch = info(id)
    if kind then
        S.play3d(file("dig", kind), at(x, y, z), (1 + 1) / 2, pitch * 0.8, "block")
        S.count.dig = S.count.dig + 1
    end
end

-- Блок поставлен — тот же звук, что у поломки (как в 1.7.10).
S.place = S.dig

-- Шаг по блоку id под ногами.
function S.step(id, x, y, z)
    local kind, pitch = info(id)
    if kind then
        S.play3d(file("step", kind), Vec3(x, y, z), 0.15, pitch, "neutral")
        S.count.step = S.count.step + 1
    end
end

-- --- Звуки random.* (assets/sounds/random) ----------------------------------

local R = "assets/sounds/random/"
local rnd = math.random
S.count.eat, S.count.drink, S.count.burp, S.count.pop, S.count.click = 0, 0, 0, 0, 0

-- random.eat (EntityPlayer.updateItemUse): громкость 0.5 или 1, тон ±0.2.
function S.eat(x, y, z)
    S.play3d(R .. "eat" .. rnd(3) .. ".ogg", Vec3(x, y, z), 0.5 + 0.5 * rnd(0, 1), (rnd() - rnd()) * 0.2 + 1, "player")
    S.count.eat = S.count.eat + 1
end

-- random.drink: громкость 0.5, тон 0.9..1.
function S.drink(x, y, z)
    S.play3d(R .. "drink.ogg", Vec3(x, y, z), 0.5, rnd() * 0.1 + 0.9, "player")
    S.count.drink = S.count.drink + 1
end

-- random.burp (ItemFood.onEaten): громкость 0.5, тон 0.9..1.
function S.burp(x, y, z)
    S.play3d(R .. "burp.ogg", Vec3(x, y, z), 0.5, rnd() * 0.1 + 0.9, "player")
    S.count.burp = S.count.burp + 1
end

-- random.pop (EntityItem.onCollideWithPlayer): 0.2, ((r − r)·0.7 + 1)·2.
function S.pop(x, y, z)
    S.play3d(R .. "pop.ogg", Vec3(x, y, z), 0.2, ((rnd() - rnd()) * 0.7 + 1) * 2, "player")
    S.count.pop = S.count.pop + 1
end

-- random.click — нажатие кнопки интерфейса (GuiButton.func_146113_a): 0.25, тон 1.
function S.click()
    PlaySound(R .. "click.ogg", 0.25, 1, "master")
    S.count.click = S.count.click + 1
end

-- Приземление с высоты на блок id (EntityLivingBase.fall): звук шага его
-- материала, громкость ×0.5, тон ×0.75.
function S.land(id, x, y, z)
    local kind, pitch = info(id)
    if kind then
        S.play3d(file("step", kind), Vec3(x, y, z), 0.5, pitch * 0.75, "neutral")
        S.count.land = (S.count.land or 0) + 1
    end
end

-- --- События звуков (sounds.json 1.7.10) -------------------------------------
-- Имя события → варианты файлов (assets/sounds/<путь>N.ogg, вариант — случайный)
-- и категория громкости (шина движка: master × категория). Игра зовёт событие
-- по имени, как World.playSoundEffect, а не файл напрямую.
local EVENTS = {
    ["entity.experience_orb.pickup"] = {"random/orb", 0, "player"},
    ["entity.player.levelup"] = {"random/levelup", 0, "player"},
    ["random.chestopen"]   = {"random/chestopen", 0, "block"},
    ["random.chestclosed"] = {"random/chestclosed", 0, "block"},
    ["mob.pig.say"]        = {"mob/pig/say", 3, "neutral"},
    ["mob.pig.death"]      = {"mob/pig/death", 0, "neutral"},
    ["mob.pig.step"]       = {"mob/pig/step", 5, "neutral"},
    ["step.grass"]         = {"step/grass", 6, "neutral"},
    ["step.gravel"]        = {"step/gravel", 4, "neutral"},
    ["dig.grass"]          = {"dig/grass", 4, "block"},
    ["dig.gravel"]         = {"dig/gravel", 4, "block"},
    ["item.shovel.flatten"] = {"item/shovel/flatten", 4, "block"},
    -- Игрок (категория «игроки»): удар — game.player.hurt (damage/hit1–3),
    -- падение — game.player.hurt.fall.small / .big (damage/fallsmall, fallbig;
    -- у набора 1.7.10 большой вариант один — fallbig.ogg).
    ["game.player.hurt"]   = {"damage/hit", 3, "player"},
    ["damage.fallsmall"]   = {"damage/fallsmall", 0, "player"},
    ["damage.fallbig"]     = {"damage/fallbig", 0, "player"},
}
S.EVENTS = EVENTS
S.count.events = {}

-- Путь файла события (вариант — случайный, как SoundEventAccessorComposite).
function S.eventFile(name)
    local e = EVENTS[name]
    if not e then return nil end
    if e[2] == 0 then return "assets/sounds/" .. e[1] .. ".ogg", e[3] end
    return string.format("assets/sounds/%s%d.ogg", e[1], math.random(e[2])), e[3]
end

-- Звук события name в точке (x, y, z): громкость и тон — как у вызова
-- оригинала; затухание по расстоянию и громкость категории — движок.
function S.event(name, x, y, z, vol, pitch)
    local path, cat = S.eventFile(name)
    if not path then return false end
    S.play3d(path, Vec3(x, y, z), vol or 1, pitch or 1, cat)
    S.count.events[name] = (S.count.events[name] or 0) + 1
    return true
end

-- Вспашка мотыгой (ItemHoe.onItemUse): step.gravel (звук шага грядки),
-- громкость (1 + 1)/2, тон 1·0.8, из центра клетки.
function S.till(x, y, z)
    S.event("step.gravel", x + 0.5, y + 0.5, z + 0.5, (1 + 1) / 2, 0.8)
    S.count.till = (S.count.till or 0) + 1
end

-- Посадка семян: step.grass (материал пшеницы — трава), громкость и тон —
-- как у постановки блока: (1 + 1)/2 и 1·0.8.
function S.plant(x, y, z)
    S.event("step.grass", x + 0.5, y + 0.5, z + 0.5, (1 + 1) / 2, 0.8)
end

-- Сколько вариантов у материала — для проверки, что файлы на месте.
S.VARIANTS = VARIANTS
S.kindOf = info

local LIQUID = "assets/sounds/liquid/"
function S.waterSplash(x,y,z,volume)
    S.play3d(LIQUID..(rnd(2)==1 and "splash.ogg" or "splash2.ogg"),Vec3(x,y,z),math.max(.08,volume),1+(rnd()-rnd())*.4,"player")
end
function S.waterSwim(x,y,z,volume)
    S.play3d(LIQUID.."swim"..rnd(4)..".ogg",Vec3(x,y,z),volume,1+(rnd()-rnd())*.4,"player")
end
function S.waterFlow(x,y,z)
    S.play3d(LIQUID.."water.ogg",Vec3(x,y,z),.3+rnd()*.25,.5+rnd()*.75,"block")
end

return S
