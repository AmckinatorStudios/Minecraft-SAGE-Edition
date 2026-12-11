local function createState()
-- ---------------------------------------------------------------------------
-- hud.lua — то, что поверх мира: прицел, здоровье, экран загрузки, отладка (F3).
-- ---------------------------------------------------------------------------
local U = require "ui"
local W = require "world"
local XP = require "experience"
local L = require "hudlayout"

local Hud = {}

local debugTimer = 0
local root, cross1, cross2, loadPanel, debugLabel, flash
local hearts, foods, xpFill, xpLabel = {}, {}, nil, nil
local xpOutline = {}
local lastXpWidth, lastXpLevel
local airIcons, airFull, airBurst = {}, -1, -1
local ICONS = "assets/ui/icons.png"
Hud.health = 20
Hud.food = 20
-- Голод выключен, пока в игре почти нечего есть: без полоски еды, сытость
-- не тратится, здоровье восстанавливается само. Включить — true.
Hud.HUNGER = true
-- FoodStats 1.7.10: сытость 0..20, насыщение (сначала тратится оно), усталость.
Hud.saturation = 5
Hud.exhaustion = 0
local foodTimer = 0
local XP_ICONS = "assets/ui/xp-icons.png"

-- Сердца и еда — значки набора текстур (icons.png): пустая ячейка снизу и
-- полный/половинный значок поверх.
function Hud.buildIcons()
    lastXpWidth, lastXpLevel = nil, nil
    airFull, airBurst = -1, -1
    local panel=L.group(root,"Bottom status")
    local size=L.ICON
    for i = 1, 10 do
        local hx,fx,y=L.heartX(i),L.foodX(i),L.STATUS_TOP
        local bubble=L.sprite(panel,"Oxygen "..i,fx,L.AIR_TOP,size,size,
            "assets/ui/oxygen-icons.png",{16,18,9,9})
        bubble.order=40+i
        bubble.visible=false
        airIcons[i]=bubble
        local back = L.sprite(panel, "Heart Back " .. i, hx, y, size, size, ICONS, "heart_empty")
        -- Белый слой — потерянное здоровье в моргании после удара (GuiIngame).
        local lost = L.sprite(panel, "Heart Lost " .. i, hx, y, size, size, ICONS, "heart_full_flash")
        back.order, lost.order = 3 * i, 3 * i + 1
        lost.visible = false
        local h = L.sprite(panel, "Heart " .. i, hx, y, size, size, ICONS, "heart_full")
        h.order = 3 * i + 2
        hearts[i] = {el = h, back = back, lost = lost, lostShown = "", backShown = "heart_empty"}
        if Hud.HUNGER then
            local backFood = L.sprite(panel, "Food Back " .. i, fx, y, size, size, ICONS, "food_empty")
            backFood.order = 3 * i
            local f = L.sprite(panel, "Food " .. i, fx, y, size, size, ICONS, "food_full")
            f.order = 3 * i + 1
            foods[i] = {el = f}
        end
    end
    local xpBack = L.sprite(panel,"XP Back",L.BAR_X,L.XP_TOP,L.BAR_W,L.XP_H,XP_ICONS,{0,64,182,5})
    xpBack.order = -2
    xpFill = L.sprite(panel,"XP Fill",L.BAR_X,L.XP_TOP,L.BAR_W,L.XP_H,XP_ICONS,{0,69,182,5})
    xpFill.order = -1
    xpFill.visible = false
    for i,d in ipairs({{-1,0},{1,0},{0,-1},{0,1}}) do
        xpOutline[i] = L.text(panel,"XP Outline "..i,-30+d[1],L.LEVEL_TOP+d[2],60,9,Vec4(0,0,0,1),51,false,"assets/fonts/ascii.png")
    end
    xpLabel = L.text(panel,"XP Level",-30,L.LEVEL_TOP,60,9,Vec4(128/255,1,32/255,1),52,false,"assets/fonts/ascii.png")
end

-- Значок ряда i (1..10) при значении value (0..20): полный, половина, нет.
local function setRow(row, value, prefix)
    value = math.ceil(math.max(0, math.min(20, value)))
    for i = 1, 10 do
        local v = value - (i - 1) * 2
        local piece = v >= 2 and "_full" or (v == 1 and "_half" or "")
        local it = row[i]
        if it.shown ~= piece then
            it.shown = piece
            if piece == "" then it.el.visible = false
            else
                it.el.visible = true
                it.el.sprite = prefix .. piece
            end
        end
    end
end

-- Еда (FoodStats.addStats): сытость + n, насыщение + n·модификатор·2, но
-- не больше сытости. Есть можно, только пока не сыт (canEat).
function Hud.eat(n, satMod)
    if not Hud.HUNGER or Hud.food >= 20 then return false end
    Hud.food = math.min(20, Hud.food + n)
    Hud.saturation = math.min(Hud.saturation + n * (satMod or 0.3) * 2, Hud.food)
    return true
end

-- Усталость (addExhaustion): бег 0.1 на блок, ходьба 0.01, прыжок 0.2,
-- прыжок с разбега 0.8, удар 0.3, поломка блока 0.025; предел 40.
function Hud.addExhaustion(x)
    Hud.exhaustion = math.min(Hud.exhaustion + x, 40)
end

-- FoodStats.onUpdate — раз в игровой тик: усталость больше 4 съедает
-- насыщение, а когда его нет — сытость; сытость от 18 лечит сердце раз в
-- 80 тиков (ценой 3 усталости), на нуле — смертельный урон раз в 80 тиков.
function Hud.foodTick()
    if Hud.exhaustion > 4 then
        Hud.exhaustion = Hud.exhaustion - 4
        if Hud.saturation > 0 then Hud.saturation = math.max(Hud.saturation - 1, 0)
        else Hud.food = math.max(Hud.food - 1, 0) end
    end
    if Hud.food >= 18 and Hud.health > 0 and Hud.health < 20 then
        foodTimer = foodTimer + 1
        if foodTimer >= 80 then
            Hud.health = Hud.health + 1
            Hud.addExhaustion(3)
            foodTimer = 0
        end
    elseif Hud.food <= 0 then
        foodTimer = foodTimer + 1
        if foodTimer >= 80 then
            Hud.damage(1, "starvation")
            foodTimer = 0
        end
    else
        foodTimer = 0
    end
end

-- Сохранение и загрузка сытости.
function Hud.saveFood()
    return {health = Hud.health, food = Hud.food, saturation = Hud.saturation, exhaustion = Hud.exhaustion}
end
function Hud.loadFood(t)
    if type(t) ~= "table" then return end
    Hud.health = t.health or Hud.health
    Hud.food = t.food or Hud.food
    Hud.saturation = t.saturation or Hud.saturation
    Hud.exhaustion = t.exhaustion or Hud.exhaustion
end
Hud.debug = false
local fps, fpsTimer, frames = 0, nil, 0
local flashTimer = 0

-- Чат — chat.lua (GuiNewChat/GuiChat); здесь — только вход для сообщений.
function Hud.chat(text) require("chat").add(text) end

function Hud.init()
    root = U.screen("HUD", 4)
    -- Прицел инвертирует то, что под ним (как в Minecraft 1.7.10:
    -- ONE_MINUS_DST_COLOR / ONE_MINUS_SRC_COLOR) — тёмный на небе, светлый
    -- в пещере, виден на любой поверхности.
    local cross = U.sprite(root, "Crosshair", "center", 0, 0, 15 * U.HUD, 15 * U.HUD, ICONS, "crosshair")
    cross.blend = "invert"

    Hud.buildIcons()
    flash = U.fill(root, "Damage Flash", "top_left", 0, 0, 10, 10, Vec4(0.8, 0, 0, 0))
    flash.stretch = "both"


    debugLabel = U.label(root, "Debug", "top_left", 8, 8, 640, 400, "", 1)
    debugLabel.valign = "top"
    debugLabel.pad = 0
    debugLabel.visible = false

    local lp = U.screen("Loading", 50)
    local bg = U.fill(lp, "Loading Back", "top_left", 0, 0, 10, 10, Vec4(0.10, 0.11, 0.13, 1))
    bg.stretch = "both"
    U.label(lp, "Loading Title", "center", 0, -20, 500, 40, "SAGE Craft", 2.6, true)
    local sub = U.label(lp, "Loading Text", "center", 0, 24, 500, 24, "Generating world…", 1.3, true)
    sub.text_color = U.MUTED
    loadPanel = lp
end

-- Прятать полоски и прицел, пока открыто главное меню.
function Hud.setVisible(on)
    if root then U.show(root, on) end
end

function Hud.loading(on)
    if loadPanel then U.show(loadPanel, on) end
end

function Hud.toggleDebug()
    Hud.debug = not Hud.debug
    debugTimer = 0
    debugLabel.visible = Hud.debug
end

-- Моргание сердец после удара (GuiIngame.renderIngameGui 1.7.10): пока
-- неуязвимость ≥ 10 тиков, каждые 3 тика рамки белые, а потерянное здоровье —
-- белыми сердцами; «прежнее» здоровье держится секунду после удара.
Hud.lastHealth, Hud.lastHealthAt = 20, 0
function Hud.blinkHearts()
    local resist = require("hurt").resist
    local now = Time.total()
    if Hud.health < Hud.lastHealth and resist > 0 then
        Hud.lastHealthAt = now
    elseif now - Hud.lastHealthAt > 1 then
        Hud.lastHealth = Hud.health
        Hud.lastHealthAt = now
    end
    if Hud.health > Hud.lastHealth then Hud.lastHealth = Hud.health end
    local flag = resist >= 10 and (resist // 3) % 2 == 1
    for i = 1, 10 do
        local it = hearts[i]
        local back = flag and "heart_empty_flash" or "heart_empty"
        if it.backShown ~= back then it.backShown = back; it.back.sprite = back end
        local lost = ""
        if flag then
            local k = (i - 1) * 2
            if k + 1 < Hud.lastHealth then lost = "heart_full_flash"
            elseif k + 1 == Hud.lastHealth then lost = "heart_half_flash" end
        end
        if it.lostShown ~= lost then
            it.lostShown = lost
            it.lost.visible = lost ~= ""
            if lost ~= "" then it.lost.sprite = lost end
        end
    end
end

function Hud.damage(n, cause)
    if require("coop").guest() then return end
    Hud.health = math.max(0, Hud.health - n)
    -- Красной вспышки экрана у 1.7.10 нет — удар виден по камере и сердцам.
    if Hud.health == 0 then
        -- Падение насмерть — возвращение на точку появления, рюкзак цел:
        -- в песочнице наказание за ошибку не должно стоить часа работы.
        local P = require "player"
        local G = require "gen"
        local x, y, z = G.spawnPoint()
        P.spawnAt(x, y + 1, z)
        Hud.health, Hud.food, Hud.saturation, Hud.exhaustion = 20, 20, 5, 0
        foodTimer = 0
        if cause == "starvation" then Hud.chat("Ты умер от голода.") end
    end
end

function Hud.profileText()
    local Prof = require "profile"
    local pigs, frozen = 0, 0
    for _, p in ipairs(require("pig").list) do if p.frozen then frozen = frozen + 1 else pigs = pigs + 1 end end
    local out = {string.format("\nScript %.2f ms (peak %.2f)  Lua %.1f MB  pigs %d (+%d asleep)",
        Prof.frameAvg, Prof.framePeak, collectgarbage("count") / 1024, pigs, frozen)}
    for _, line in ipairs(Prof.lines(8)) do out[#out + 1] = line end
    -- Движок (если профилировщик включён: --profile=1 или SAGE_PROFILE=1):
    -- кадр CPU/GPU, память процесса и его участки.
    if Prof.engine then
        out[#out + 1] = string.format("Engine: %s, RAM %.0f MB, task workers %d busy %.0f ms",
            profile.summary(), profile.memory_mb(), tasks and tasks.workers() or 0, tasks and tasks.busy_ms() or 0)
        for _, line in ipairs(Prof.engineLines(8)) do out[#out + 1] = line end
    end
    return table.concat(out, "\n")
end

-- GuiIngame 1.7.10: full bubbles then the disappearing bubble, right-aligned.
function Hud.airRow(air, submerged)
    local full,burst = 0,0
    if submerged then
        air=math.max(0,math.min(300,air))
        full=math.ceil((air-2)*10/300)
        burst=math.ceil(air*10/300)-full
    end
    if full==airFull and burst==airBurst then return end
    airFull,airBurst=full,burst
    for i=1,10 do
        local icon=airIcons[i]
        icon.visible=i<=full+burst
        if i<=full+burst then icon.sprite=i<=full and {16,18,9,9} or {25,18,9,9} end
    end
end

function Hud.update(dt)
    frames = frames + 1
    local stamp = Time.clock()
    fpsTimer = fpsTimer or stamp
    if stamp - fpsTimer >= 0.5 then
        fps = frames / (stamp - fpsTimer)
        frames, fpsTimer = 0, stamp
    end
    -- Сытость тратится на движение (бег и прыжки — больше), здоровье
    -- восстанавливается, только пока игрок сыт; голод отнимает здоровье.
    -- Сытость и лечение — по игровым тикам (FoodStats.onUpdate).
    Hud.foodAcc = (Hud.foodAcc or 0) + dt
    local n = 0
    while not require("coop").guest() and Hud.foodAcc >= 0.05 and n < 5 do
        Hud.foodAcc, n = Hud.foodAcc - 0.05, n + 1
        Hud.foodTick()
    end
    local P=require "player"
    Hud.airRow(P.air or 300,P.headInWater and not require("interact").creative)
    setRow(hearts, Hud.health, "heart")
    Hud.blinkHearts()
    if Hud.HUNGER then setRow(foods, Hud.food, "food") end
    -- Заливка не растягивается: обрезаем тот же участок оригинального атласа.
    local frac = math.max(0, math.min(1, XP.progress / XP.toNext(XP.level)))
    local w = math.floor(L.BAR_W * frac)
    if lastXpWidth ~= w then
        xpFill.visible = w > 0
        if w > 0 then
            xpFill.place(L.rect(L.BAR_X,L.XP_TOP,w,L.XP_H))
            xpFill.sprite = {0, 69, w, 5}
        end
        lastXpWidth = w
    end
    if lastXpLevel ~= XP.level then
        local label = XP.level > 0 and tostring(XP.level) or ""
        for _, outline in ipairs(xpOutline) do outline.text=label end
        xpLabel.text = label
        lastXpLevel = XP.level
    end
    flashTimer = math.max(0, flashTimer - dt)
    flash.color = Vec4(0.8, 0, 0, flashTimer)

    debugTimer = debugTimer - dt
    if Hud.debug and debugTimer <= 0 then
        debugTimer = 0.2
        local P = require "player"
        local Sky = require "sky"
        local C = require "chunks"
        local n, secs = 0, 0
        for _ in pairs(W.chunks) do n = n + 1 end
        for _ in pairs(C.objects) do secs = secs + 1 end
        local bx, by, bz = math.floor(P.pos.x), math.floor(P.pos.y), math.floor(P.pos.z)
        debugLabel.text = string.format(
            "SAGE Craft   %.0f fps\nXYZ: %.2f / %.2f / %.2f\nBlock: %d %d %d   chunk %d %d\n" ..
            "Light: sky %d, block %d   day %.2f\nFacing: %.1f / %.1f\nChunks %d, sections %d, view %d\nTime of day %.3f\nBiome: %s",
            fps, P.pos.x, P.pos.y, P.pos.z, bx, by, bz, bx // 16, bz // 16,
            W.sky(bx, by + 1, bz), W.blockLight(bx, by + 1, bz), Sky.daylight,
            P.yaw, P.pitch, n, secs, C.radius, Sky.time, select(2, require("gen").column(bx, bz)))
            -- Профилировщик (profile.lua): кадр скрипта, память Lua, существа и
            -- самые дорогие системы — среднее / пик за 2 с, мс.
            .. Hud.profileText()
    end
end

return Hud
end
local state=createState()
state.new=createState
return state
