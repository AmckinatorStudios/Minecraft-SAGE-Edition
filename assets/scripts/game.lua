-- ---------------------------------------------------------------------------
-- game.lua — точка входа SAGE Craft. Висит на сущности «Game» в main.sage.
--
-- Порядок в кадре: ввод -> игрок (движется) -> мир (догружается вокруг
-- НОВОЙ позиции) -> взаимодействие с блоками -> небо и облака -> экран.
-- Модули — обычные require: общее состояние мира одно на все скрипты.
-- ---------------------------------------------------------------------------
local W      = require "world"
local Fluid  = require "fluid"
local WaterFx = require "waterfx"
local FluidInteraction = require "fluidinteraction"
local B      = require "blocks"
local G      = require "gen"
local A      = require "atlas"
local C      = require "chunks"
local L      = require "light"
local P      = require "player"
local Sky    = require "sky"
local Clouds = require "clouds"
local Precip = require "precipitation"
local Calendar = require "seasoncalendar"
local WinterGround = require "winterground"
local Ore = require "redstoneore"
local Inv    = require "inventory"
local Hud    = require "hud"
local HudLayout = require "hudlayout"
local Act    = require "interact"
local Drops  = require "drops"
local XP     = require "experience"
local Avatar = require "avatar"
local Hand   = require "hand"
local HeldLight = require "heldlight"
local Save   = require "save"
local Auto   = require "autopilot"
local Furn   = require "furnace"
local Menu   = require "menu"
local Fall   = require "falling"
local Music  = require "music"
local Snd    = require "sounds"
local Anim   = require "anim"
local Arrows = require "arrows"
local Snowballs=require "snowballs"
local Map    = require "map"
local Mat    = require "mat"
local Camera = require "playercamera"
local Hurt   = require "hurt"
local Pano   = require "panorama"
local Worlds = require "worlds"
local Prof   = require "profile"
local Col    = require "colliders"
local Coop,CoopGame=require("coop"),require("coopgame")
local lanRestartMessage


local playerObj, cameraObj
local started = false
local soakT, soakC
local deferredChecks = nil     -- --gencheck: проверки, что идут по кадру
local loading = false
local worldOpen = false        -- мир выбран и строится/идёт (до этого — только меню)
local quitting = nil           -- «Save and Quit to Title» по шагам
local hidePlayerHand, hideHud = false, false
local thirdPerson = 0          -- 0 — глазами, 1 — сзади, 2 — спереди
local MOUSE_SENS = 0.15
local MOUSE_INVERT = false

local boundOffKey="F"
local function bindControls()
    BindAction("Forward",   {"W", "UP"})
    BindAction("Back",      {"S", "DOWN"})
    BindAction("Left",      {"A", "LEFT"})
    BindAction("Right",     {"D", "RIGHT"})
    BindAction("Jump",      "SPACE")
    BindAction("Sneak",     "LEFT_SHIFT")
    BindAction("Sprint",    "LEFT_CONTROL")
    BindAction("Break",     "MOUSE_LEFT")
    BindAction("Place",     "MOUSE_RIGHT")
    BindAction("Pick",      "MOUSE_MIDDLE")
    BindAction("Inventory", "E")
    BindAction("Drop",      "Q")
    BindAction("Swap Off Hand","F")
    BindAction("View",      "F5")
    BindAction("Debug",     "F3")
    BindAction("Hide HUD",  "F1")
    BindAction("Screenshot", "F2")
    BindAction("MenuConfirm", {"ENTER", "KP_ENTER"})
    BindAction("Skin",      "K")
    BindAction("Chat",      "T")
    BindAction("Pause",     "ESCAPE")
    BindAction("Fullscreen", "F11")
    for i = 1, 9 do BindAction("Slot " .. i, tostring(i)) end
end

local function readInput()
    local inp = {forward = 0, strafe = 0}
    if IsActionDown("Forward") then inp.forward = inp.forward + 1 end
    if IsActionDown("Back") then inp.forward = inp.forward - 1 end
    if IsActionDown("Right") then inp.strafe = inp.strafe + 1 end
    if IsActionDown("Left") then inp.strafe = inp.strafe - 1 end
    inp.jump = IsActionDown("Jump")
    inp.jumpPressed = WasActionPressed("Jump")
    inp.sneak = IsActionDown("Sneak")
    inp.descend = inp.sneak
    inp.sprintPressed = WasActionPressed("Sprint")
    inp.sprintDown = IsActionDown("Sprint")
    inp.forwardPressed = WasActionPressed("Forward")
    -- Проверка снимками: присед и ходьба без рук.
    if LaunchFlag("sneak") then inp.sneak = true; inp.descend = true end
    if LaunchFlag("walk") then inp.forward = 1 end
    return inp
end

local xpView={}
local function placeCamera()
    local x, y, z = P.viewPosition()
    local ex, ey, ez = P.viewEye()
    playerObj.Transform.Position = Vec3(x, y, z)
    playerObj.Transform.Rotation = Vec3(0, P.yaw, 0)
    local dx, dy, dz = P.lookDir()

    -- Optional QA orbit; normal F5 uses the interpolated eye and a solid sweep.
    local orbit = tonumber(LaunchArg("orbit") or "")
    local m
    if orbit and thirdPerson ~= 0 then
        m = Mat.identity()
        local r = math.rad(orbit)
        Mat.translate(m, math.sin(r) * 3.2, 1.1, math.cos(r) * 3.2)
        Mat.rotate(m, orbit, 0, 1, 0)
        Mat.rotate(m, -6, 1, 0, 0)
    else
        local bob = Camera.bobMatrix(Anim, Menu.options.viewBobbing)
        m = Camera.localPose(ex, ey, ez, y, dx, dy, dz, P.yaw, P.pitch, thirdPerson, bob, Hurt.roll())
    end
    Mat.applyTo(cameraObj, m)
    local cam = cameraObj:GetCamera()
    local rendered = cameraObj:WorldPosition()
    if cam and not Pano.active then
        local fov = Camera.fov(Menu.options.fov, P.renderFraction(), FluidInteraction.point(rendered.x,rendered.y,rendered.z))
        if math.abs(cam.Fov - fov) > 0.0001 then cam.Fov = fov end
    end
    Sky.follow(cameraObj)
    xpView.x,xpView.y,xpView.z=rendered.x,rendered.y,rendered.z
    local r=math.rad(P.yaw)
    local c,s=math.cos(r),math.sin(r)
    xpView.fx,xpView.fy,xpView.fz=-c*m[3]-s*m[11],-m[7],s*m[3]-c*m[11]
    xpView.rx,xpView.ry,xpView.rz=c*m[1]+s*m[9],m[5],-s*m[1]+c*m[9]
    xpView.ux,xpView.uy,xpView.uz=c*m[2]+s*m[10],m[6],-s*m[2]+c*m[10]
    xpView.fov=cam and cam.Fov or 70
    return ex, ey, ez, dx, dy, dz, rendered
end

-- Мир: сохранение, зерно, игрок, рюкзак — ПОСЛЕ выбора в меню (или сразу —
-- для прогонов и снимков). До этого ничего не генерируется.
local resolveSpawn=false
local function bootGenMode()
    if LaunchFlag("legacygen") then return G.LEGACY end
    if LaunchFlag("terrain3") then return G.CLASSIC end
    return G.LATEST
end
local function bootBiome()
    local f=(LaunchArg("genbiome") or ""):lower()
    if f=="ice_plains" or f=="iceplains" then f="snow" end
    if f=="plains" or f=="forest" or f=="desert" or f=="snow" then return f end
end
local function openWorld(w)
    local loaded,err
    if w.lan then loaded=w.data
    elseif not w.new and not LaunchFlag("fresh") then loaded,err=Save.load(w.slot) end
    if err then
        logError("SAGE Craft: " .. err .. " (" .. w.slot .. ")")
        return false,err
    end
    Save.slot,Save.world,Save.data=w.slot,w,loaded
    Save.guest=w.lan==true
    if not w.lan then CoopGame.saved=loaded and loaded.lanPeers or {} end
    local seed=math.tointeger(tonumber(LaunchArg("seed") or ""))
    if loaded and loaded.seed then seed=loaded.seed end
    if not seed then seed=w.new and math.random(0) or 1337 end
    local version=loaded and loaded.gen or bootGenMode()
    local biome=loaded and loaded.biome or not loaded and bootBiome() or nil
    if biome and not require("genbiomes").climate[biome] then biome=nil end
    if version>=G.CLASSIC and (not tasks or not tasks.run) and not LaunchFlag("syncgen") then
        return false,"The world generator needs a current SAGE Player with background tasks."
    end
    G.init(seed,version,biome)
    require("herobrine").load(loaded and loaded.herobrine, w.new == true and w.herobrineEnabled == true, seed)
    resolveSpawn=G.version>=G.CLASSIC and not (loaded and loaded.player)
    P.setFlying(false)
    Inv.init(loaded and loaded.inventory)
    C.edits = loaded and loaded.edits or {}
    Fluid.reset(loaded and loaded.fluids,loaded~=nil)
    WaterFx.reset();P.onDrown=WaterFx.onDrown
    WinterGround.reset()
    Furn.load(loaded and loaded.furnaces)
    Map.load(loaded and loaded.maps)
    require("plants").load(loaded and loaded.plants)
    -- Свиньи и участки, где животные уже появлялись (до генерации участков).
    require("crops").load() -- all generated and edited cells are indexed as their chunks load
    require("chest").load(loaded and loaded.chests)
    require("zombie").clear()
    require("pig").load(loaded and loaded.pigs)
    require("pig").loadChunks(loaded and loaded.pigChunks)

    local sx, sy, sz = G.spawnPoint()
    -- Компас смотрит на точку появления мира (World.getSpawnPoint).
    local savedSpawn=loaded and loaded.spawn
    local sx0,sz0=sx,sz
    if type(savedSpawn)=="table" and type(savedSpawn.x)=="number" and type(savedSpawn.z)=="number" then sx0,sz0=savedSpawn.x,savedSpawn.z end
    local offset=G.version==G.LEGACY and .5 or 0
    require("needle").spawnX,require("needle").spawnZ=sx0+offset,sz0+offset
    if loaded and loaded.player then
        sx, sy, sz = loaded.player.x, loaded.player.y, loaded.player.z
        P.yaw, P.pitch = loaded.player.yaw or 0, loaded.player.pitch or 0
        Hud.loadFood(loaded.player.food)
    end
    Sky.load(loaded)
    P.pos.x, P.pos.y, P.pos.z = sx, sy, sz
    -- Параметры для снимков и проверки: время суток, вид, взгляд.
    Sky.setTime(tonumber(LaunchArg("time") or ""))
    if (LaunchArg("weather") or "") ~= "" then require("weather").set(LaunchArg("weather")) end
    Sky.flashFlag = LaunchFlag("lightning")
    thirdPerson = tonumber(LaunchArg("third") or "") or 0
    P.yaw = tonumber(LaunchArg("yaw") or "") or P.yaw
    P.pitch = tonumber(LaunchArg("pitch") or "") or P.pitch
    -- Для проверки анимаций: меч, лук со стрелами, еда, вода, карта, блок.
    if LaunchFlag("animkit") then
        for _, k in ipairs({{"diamond_sword", 1}, {"bow", 1}, {"apple", 16}, {"potion", 1}, {"empty_map", 1},
                            {"cobblestone", 64}, {"iron_pickaxe", 1}, {"stick", 16}, {"arrow", 64}, {"compass", 1},
                            {"clock", 1}}) do
            Inv.add(B.byName[k[1]].id, k[2])
        end
    end
    if LaunchFlag("kit") then
        for _, n in ipairs({"torch", "glowstone", "planks", "diamond_sword", "stone_pickaxe", "cobblestone", "log", "stick", "iron_pickaxe",
                            "oak_sapling", "spruce_sapling", "birch_sapling", "jungle_sapling", "acacia_sapling",
                            "dark_oak_sapling", "bone_meal", "shears"}) do
            Inv.add(B.byName[n].id, B.byName[n].stack)
        end
    end
    -- Для снимков: инструменты с разным износом (полоска прочности).
    if LaunchFlag("weardemo") then
        local parts = {0.1, 0.35, 0.6, 0.85, 0.97}
        local k = 0
        for i = 1, Inv.SIZE do
            local s = Inv.slots[i]
            local d = s and B.byId[s.id]
            if d and d.uses then
                k = k + 1
                s.wear = math.floor((d.uses - 1) * parts[(k - 1) % #parts + 1])
            end
        end
    end
    Sky.init()
    Clouds.init(seed)
    Precip.reset()
    Hud.init()
    require("chat").init()
    Hud.loading(false)          -- загрузку показывает меню (Loading world)
    Hand.init(cameraObj)
    Avatar.init(playerObj)
    Drops.init()
    Drops.load(loaded and loaded.drops)
    XP.init()
    XP.load(loaded and loaded.experience)
    XP.onPickup = function(x,y,z)
        Snd.event("entity.experience_orb.pickup",x,y,z,0.1,0.5*((math.random()-math.random())*0.7+1.8))
    end
    XP.onLevel = function(x,y,z,level)
        Snd.event("entity.player.levelup",x,y,z,0.75*math.min(level/30,1),1)
    end
    Snowballs.clear()
    Inv.restorePending(loaded and loaded.pendingInventory)
    Act.init()
    Auto.init()
    Menu.applyOptions()
    worldOpen, loading = true, true
    Hud.setVisible(false)
    Inv.setHudVisible(false)
    if w.new and not Save.write() then logError("SAGE Craft: could not create initial save") end      -- мир в списке сразу, даже если игру закроют на загрузке
    log("SAGE Craft: opening world '" .. w.name .. "' (" .. w.slot .. ")" .. (w.new and ", new" or ""))
    return true
end

-- Настройки (меню Options) — к игре.
function Menu.applyOptions()
    local o = Menu.options
    local bind=Menu.offHandKey()
    if bind~=boundOffKey and RebindAction("Swap Off Hand",bind) then boundOffKey=bind end
    SetUIPixelViewport(Menu.guiScale(), 320, 240, require("ui").HUD)
    o.render = C.clampRadius(o.render)
    C.radius = C.clampRadius(tonumber(LaunchArg("view") or "") or o.render)
    -- Мышь (EntityRenderer.updateCameraAndRender): f = s·0.6 + 0.2,
    -- градусов на пиксель — f³·8·0.15; ось Y — с переворотом по настройке.
    local f = o.sensitivity * 0.6 + 0.2
    MOUSE_SENS = f * f * f * 8 * 0.15
    MOUSE_INVERT = o.invertY == true
    require("lightmap").gamma = o.gamma or 0
    require("shadows").fancy = o.fancy ~= false
    -- Громкость (SoundManager 1.7.10): звук × категория × общая, всё 0..1.
    SetMasterVolume(o.master)
    for _, c in ipairs(Menu.SOUND_CATEGORIES) do audio.set_bus_volume(c[1], Menu.soundVolume(c[1])) end
    audio.set_bus_volume("master", 1)
    display.set_fullscreen(o.fullscreen == true)
    Music.setVolume(Menu.soundVolume("music"))
    local c = cameraObj and cameraObj:GetCamera()
    if c and not Pano.active then c.Fov = o.fov end
end

local function pauseWorldAudio(paused)
    if not audio.pause_bus then return end
    for _, c in ipairs(Menu.SOUND_CATEGORIES) do audio.pause_bus(c[1], paused) end
    audio.pause_bus("sfx", paused)
end

local function startGame()
    assert(fx and fx.ReplaceQuadStream and fx.SetQuadStreamActive and fx.QuadStreamSize,
        "SAGE Craft R29 requires the Particle Quad Stream API; use its bundled player or update Sage Editor")
    -- Keep the same collector as R10; the long-session weather regression
    -- was accumulating native mesh geometry, not the GC policy.
    collectgarbage("generational")
    bindControls()
    playerObj = FindObject("Player")
    cameraObj = FindObject("Player Camera")
    require("lightmap").init()   -- до первого материала, который её читает
    -- Кадр — проходами, как у EntityRenderer 1.7.10: небо (своя дальность,
    -- светила на 100 блоках при любой прорисовке), поверх — светила и звёзды,
    -- потом мир со сброшенной глубиной, последней — рука от первого лица со
    -- своей проекцией (поле зрения 70, ближняя плоскость 0.05) и снова
    -- сброшенной глубиной: в блоки она не уходит.
    camera.set_passes(cameraObj, {
        {layers = {"sky"}, far = 1000},
        {layers = {"sky_top"}, far = 1000},
        {layers = {"default"}, clear_depth = true},
        {layers = {Hand.LAYER}, clear_depth = true, fov = 70, near = 0.05},
    })
    local atlasStart = Time.clock()
    A.build()
    log(string.format("SAGE Craft: atlas ready in %.1f ms", (Time.clock() - atlasStart) * 1000))
    if LaunchFlag("gencheck") then G.init(math.tointeger(tonumber(LaunchArg("seed") or "")) or 1337,bootGenMode(),bootBiome()) end
    -- Проверка генерации без игры: --gencheck (итог — строка GENCHECK в логе).
    if LaunchFlag("gencheck") then
        log(G.selfCheck())
        -- Legacy GENCHECK used to populate gameplay fixtures as a side effect.
        -- Build a small flat test-only plot instead of generating mountains on the main thread.
        if G.version>=G.CLASSIC then
            local y=62
            for cz=0,5 do for cx=0,6 do
                local c=W.newChunk(cx,cz)
                c.generated=true
                local s=W.section(c,y>>4,true)
                for i=1,256 do s[i+(y&15)*256]=B.byName.grass.id|(15<<W.SKY_SHIFT) end
            end end
        end
        log(Anim.selfCheck())
        log(Sky.selfCheck())
        log(require("weather").selfCheck())
        log(require("lightmap").selfCheck())
        log(Inv.selfCheck())
        log(require("chat").selfCheck())
        -- Свет факела в открытом воздухе: 14, 13, … — по одному за клетку.
        -- (Очередь волны с дырой обрывала свет через три клетки.)
        do
            local c = W.chunk(0, 0)
            L.lightChunk(c)
            local x, z = 8, 8
            local y = W.surface(x, z) + 2
            W.setId(x, y, z, B.byName.torch.id)
            L.update(x, y, z)
            local bad = 0
            for d = 0, 10 do if W.blockLight(x, y + d, z) ~= 14 - d then bad = bad + 1 end end
            log(string.format("LIGHTCHECK: %s мимо=%d (на 6 клеток выше факела %d)",
                bad == 0 and "PASS" or "FAIL", bad, W.blockLight(x, y + 6, z)))
            -- Печь: 2 руды и уголь — два слитка через 20 с; пока огонь —
            -- горящая печь, уголь (80 с) прогорел — снова обычная.
            log(require("plants").selfCheck())
            log(require("torch").selfCheck())
            -- Проверки механик блоков — по одной за кадр (OnUpdate): вместе с
            -- запуском мира в одном вызове они не укладывались в лимит
            -- времени вызова скрипта.
            deferredChecks = {
                function() return require("bounds").selfCheck() end,
                function() if not A.iconsReady then return nil end return A.selfCheck() end,
                function() return Menu.soundSelfCheck() end,
                function() return Inv.furnaceXpCheck() end,
                function() return require("needle").selfCheck() end,
                function() return P.sprintSelfCheck() end,
                function() return require("door").selfCheck() end,
                function() return require("door").escapeSelfCheck() end,
                function() return require("light").metaSelfCheck() end,
                function() return require("ladder").selfCheck() end,
                function() return require("trapdoor").selfCheck() end,
                function() return require("trapdoor").climbSelfCheck() end,
                function() return require("ui").durabilitySelfCheck() end,
                function() return B.facingSelfCheck() end,
                function() return Act.logSelfCheck(P) end,
            function() return require("heatlogcheck").logs() end,
            function() return require("heatlogcheck").ice(P) end,
            function() return require("droptest").check(P) end,
            function() return require("offhandcheck").check(P) end,
            function() if not A.iconsReady then return nil end return Avatar.checkHeld(P) end,
            function() return require("droptest").iceMesh(P) end,
            function() return require("itemtooltip").selfCheck() end,
            function() return require("panecheck").check(P) end,
    function() return require("bucketcheck").check() end,
    function() return require("torchfencecheck").check() end,
    function() return require("pathcheck").check() end,
    function() return require("doublegrasscheck").check(P) end,
    function() return require("pigcheck").raycastCheck() end,
            function() return require("fencecheck").check(P) end,
            function() return Act.breadSelfCheck(P) end,
                function() return Act.winterSupportCheck(P) end,
                function() return Snowballs.selfCheck(P) end,
                function() return require("particles").selfCheck() end,
                function() return require("pigmodel").selfCheck() end,
                function() return require("pigcheck").selfCheck(P) end,
                function() return require("cropcheck").selfCheck(P) end,
                function() return require("chestcheck").selfCheck(P) end,
                function() return require("hurtcheck").selfCheck(P) end,
                function() return require("cameracheck").selfCheck() end,
                function() return Col.selfCheck(P) end,
            }
            local fx, fy, fz = 4, W.surface(4, 4) + 1, 4
            Act.setBlock(fx, fy, fz, B.byName.furnace.id)
            local f = Furn.at(fx, fy, fz)
            f.slots[1] = {id = B.byName.iron_ore.id, n = 2}
            f.slots[2] = {id = B.byName.coal.id, n = 1}
            Furn.update(0.5)
            local litOk = W.get(fx, fy, fz) == B.byName.lit_furnace.id
            for _ = 1, 50 do Furn.update(0.5) end
            local out = f.slots[3]
            local smeltOk = out and out.id == B.byName.iron_ingot.id and out.n == 2 and not f.slots[1] and not f.slots[2]
            for _ = 1, 140 do Furn.update(0.5) end
            local outOk = W.get(fx, fy, fz) == B.byName.furnace.id
            log(string.format("FURNACECHECK: %s горит=%s слитков=%d погасла=%s",
                (litOk and smeltOk and outOk) and "PASS" or "FAIL", tostring(litOk), out and out.n or 0, tostring(outOk)))
            -- Падение: столб из двух песков в 6 клетках над землёй (под ним
            -- пусто) летит вниз телом и ложится на землю; за первые 5 тиков —
            -- ровно столько, сколько даёт физика Minecraft (разгон, не скачок).
            local sx, sz = 12, 12
            local ground = W.surface(sx, sz)
            local top = ground + 7
            local sand = B.byName.sand.id
            Act.setBlock(sx, top, sz, sand)
            Act.setBlock(sx, top + 1, sz, sand)
            Act.settle(sx, top - 1, sz)
            local inFlight = Fall.count() == 2 and W.get(sx, top, sz) == 0
            local expect, vy = 0, 0
            for _ = 1, 5 do vy = (vy - 0.04) * 0.98; expect = expect + vy end
            for _ = 1, 5 do Fall.update(0.05) end
            local smooth = inFlight and Fall.count() == 2
            for _ = 1, 200 do Fall.update(0.05) end
            local landed = Fall.count() == 0 and W.get(sx, ground + 1, sz) == sand and W.get(sx, ground + 2, sz) == sand
            log(string.format("FALLCHECK: %s в_полёте=%s за_5_тиков=%.3f лёг=%s",
                (inFlight and smooth and landed) and "PASS" or "FAIL", tostring(inFlight), expect, tostring(landed)))
        end
        W.chunks,W.dirty,W.colDirty={},{},{}
        W.seasonCollider,W.seasonMesh={},{}
        local miss = Inv.checkLayout()
        log(string.format("UICHECK: %s клеток_мимо=%d", miss == 0 and "PASS" or "FAIL", miss))
    end
    Pano.init(cameraObj)
    Menu.init({version = "0.1.0 Snow R33"})
    log("SAGE Craft: 0.1.0 Snow R33")
    Menu.onOpenWorld = openWorld
    CoopGame.configure(function(data)
        return openWorld{slot="lan_guest",name="LAN World",folder="LAN",lan=true,data=data}
    end,function(reason)
        game.Restart("LAN_CLOSED:"..tostring(reason))
    end)
    Menu.onOpenLan=function()
        local ok,msg=Coop.open(Save.world.name or "LAN World")
        return ok,msg
    end
    Menu.onJoinLan=function(code)
        return Coop.joinCode(code)
    end
    Menu.onOptions = function() Menu.applyOptions() end
    Menu.onPause = pauseWorldAudio
    Menu.onResume = function() pauseWorldAudio(false) end
    Menu.onQuitToTitle = function()
        if Coop.guest() then Coop.stop();game.Restart(Music.snapshot());return end
        Coop.stop();quitting = {stage = 0, t = 0}
    end
    Menu.applyOptions()
    if lanRestartMessage then
        Menu.openTitle();Menu.screens.serverUnavailable.message(lanRestartMessage)
        Menu.go("serverUnavailable");return
    end
    -- Прогоны и снимки (автопилот, --nomenu, демо) — сразу в мир прежнего
    -- слота «world»; обычный запуск — титульный экран.
    local direct = Auto.wanted() or LaunchFlag("nomenu") or LaunchFlag("gencheck") or LaunchFlag("openinv")
        or LaunchFlag("craftdemo") or LaunchFlag("dropdemo") or LaunchFlag("furnacedemo")
        or (LaunchArg("crack") or "") ~= ""
    if direct then
        local ok=openWorld({slot = "world", name = "World", folder = "World"})
        if not ok then Menu.openTitle() end
    else
        Menu.openTitle()
        log("SAGE Craft: main menu ready")
        -- Для снимков: сразу нужный экран (--menu=select|create|options|delete|rename).
        local m = LaunchArg("menu") or ""
        if m ~= "" then
            if m == "delete" or m == "rename" or LaunchFlag("pick") then
                Menu.go("select")
                Menu.screens.select.selected = 1
            end
            Menu.go(m)
        end
        if LaunchFlag("menutest") then require("menutest").start(openWorld) end
    end
end

function OnStart(entity)
end

function OnQuit()
    local wasGuest=Save.guest;Coop.stop()
    if not wasGuest and worldOpen and not loading and not LaunchFlag("nosave") then
        if Save.write() then log("SAGE Craft: world saved on exit")
        else logError("SAGE Craft: save on exit failed for " .. Save.slot) end
    end
end

-- Запуск не удался — одна понятная ошибка, а не поток следствий: без
-- интерфейса и рук каждый кадр падал бы на nil в другом модуле, а движок
-- снимал бы скрипт целиком, не сказав причины.
local failed = false

-- F2 — снимок экрана, как в Minecraft: файл по времени в screenshots/
-- каталога игры, в чат — его имя (со следующего кадра, в снимок не попадает).
local shotDemo = nil
local shotAt = nil
local useFor = nil
local quitAfterShot = nil
function takeScreenshot()
    local path = game.screenshot()
    Hud.chat("Saved screenshot: " .. path)
    log("Screenshot: " .. path)
end

function OnUpdate(entity, dt)
    if failed then return end
    Coop.tick(math.min(dt,.25),worldOpen and not loading and not quitting)
    Calendar.update(dt)
    Prof.enabled = Hud.debug or LaunchFlag("profile")
    Prof.frameBegin()
    if not started then
        started = true
        if game.TakeRestartData then
            local data=game.TakeRestartData()
            if type(data)=="string" and data:sub(1,11)=="LAN_CLOSED:" then
                lanRestartMessage=data:sub(12)
            else Music.restore(data) end
        end
        local ok, err = pcall(startGame)
        if not ok then
            failed = true
            local hint = ""
            if tostring(err):find("attempt to call a nil value") then
                hint = " The player is older than the game: it lacks an engine function —"
                    .. " download the latest SAGE Craft release or build the player from SAGE Engine main."
            end
            logError("SAGE Craft failed to start: " .. tostring(err) .. "." .. hint)
            return
        end
    end
    HudLayout.update()
    Music.update(worldOpen and not quitting and "game" or "menu",
        loading or quitting ~= nil or (worldOpen and Menu.active))
    -- Иконки предметов — порциями (atlas.lua: A.stepIcons).
    if not loading then Prof.run("icons", A.stepIcons, 2) end
    -- Отложенные самопроверки (--gencheck): по одной за кадр.
    if deferredChecks and #deferredChecks > 0 and worldOpen and not loading then
        local fn = table.remove(deferredChecks, 1)
        local ok, line = pcall(fn)
        if ok and line == nil then
            table.insert(deferredChecks, fn)       -- ещё не готово (иконки) — позже
        else
            log(ok and line or ("CHECKERROR: " .. tostring(line)))
        end
    end
    local motionDt = math.min(dt, 0.25)
    dt = math.min(dt, 0.1)
    -- F11 — полный экран, как в Minecraft: в меню и в мире, запоминается.
    if WasActionPressed("Fullscreen") then
        Menu.options.fullscreen = not Menu.options.fullscreen
        Menu.applyOptions()
        SaveGame("options", Menu.options, 1)
    end
    local MT = package.loaded["menutest"]
    if MT then MT.update(dt, worldOpen, loading) end

    -- Титульный экран и меню без мира: мира ещё нет, генерация не идёт.
    if not worldOpen then
        Prof.run("menu", Menu.update, dt)
        Prof.frameEnd(dt)
        return
    end

    -- Save and Quit to Title (GuiIngameMenu): кадр без интерфейса — превью
    -- мира, затем «Saving world», запись и перезапуск сцены (меню — с чистого
    -- листа: прошлый мир не держится в памяти).
    if quitting then
        quitting.t = quitting.t + dt
        if quitting.stage == 0 then
            WaterFx.reset()
            Menu.go(nil)
            Hud.setVisible(false)
            Inv.setHudVisible(false)
            hidePlayerHand = true
            HeldLight.update(P, 0)
            quitting.stage, quitting.t = 1, 0
        elseif quitting.stage == 1 and quitting.t > 0.25 then
            Save.world.preview = game.screenshot("previews/" .. Save.slot .. ".png")
            quitting.stage = 2
        elseif quitting.stage == 2 then
            Menu.saving()
            quitting.stage, quitting.t = 3, 0
        elseif quitting.stage == 3 and quitting.t > 0.2 then
            if not LaunchFlag("nosave") and not Save.write() then
                quitting=nil
                Hud.setVisible(not hideHud)
                Inv.setHudVisible(not hideHud)
                Menu.saveFailed()
                logError("SAGE Craft: save failed; returning to the pause menu")
                return
            end
            game.Restart(Music.snapshot())
            quitting.stage = 4
        end
        Menu.update(dt)
        Avatar.update(dt, P, thirdPerson ~= 0, 0)
        Hand.update(dt, false, P, 0)
        placeCamera()
        return
    end

    if loading then
        -- Мир вокруг спавна строится до того, как игрок упадёт в пустоту.
        local full=LaunchFlag("gencheck") or LaunchFlag("autopilot") or (LaunchArg("shotat") or "")~=""
        if C.genError then
            Menu.loading("Terrain generation failed. See the game log.",0)
            Menu.update(dt)
            return
        end
        local busy=C.update(P.pos.x,P.pos.z,40,not full and (G.version>=G.CLASSIC and 2 or 4) or nil)
        -- В игру — как только построены участки вокруг игрока (радиус 2,
        -- 5×5): остальное догружается уже в игре, по бюджету кадра. Раньше
        -- экран загрузки ждал весь радиус обзора (~200 участков, свет и меши)
        -- — вход в мир шёл секунды. Проверки и снимки ждут весь мир: им
        -- нужен готовый, одинаковый от запуска к запуску.
        local quick=(G.version>=G.CLASSIC or C.radius==2) and 1 or 2
        local need = full and (2 * C.radius + 1) * (2 * C.radius + 1) or (2 * quick + 1) * (2 * quick + 1)
        local have = 0
        if full then
            for _ in pairs(W.chunks) do have = have + 1 end
        else
            local pcx, pcz = math.floor(P.pos.x) // 16, math.floor(P.pos.z) // 16
            for dz = -quick, quick do
                for dx = -quick, quick do
                    local c = W.chunk(pcx + dx, pcz + dz)
                    if c and c.built then have = have + 1 end
                end
            end
        end
        Menu.loading("Building terrain", math.min(1, have / math.max(1, need)))
        Menu.update(dt)
        if resolveSpawn and C.readyAround(P.pos.x,P.pos.z,quick) then
            local x,y,z=G.pickSpawn(P.pos.x,P.pos.z)
            P.pos.x,P.pos.y,P.pos.z=x,y,z
            require("needle").spawnX,require("needle").spawnZ=x,z
            resolveSpawn=false
        end
        -- Коллайдеры вокруг игрока — до входа: иначе первые кадры луч прицела
        -- не видит блоков (их тела ещё не собраны).
        local colReady = C.readyAround(P.pos.x, P.pos.z, 1) and Col.update(P.pos.x, P.pos.y, P.pos.z, 8)
        if colReady and (not Coop.guest() or not CoopGame.awaitHost) and (full and not busy or not full and C.readyAround(P.pos.x, P.pos.z, quick)) then
            loading = false
            -- Время из параметра — с момента входа в мир: загрузка его не сдвигает.
            Sky.setTime(tonumber(LaunchArg("time") or ""))
            Menu.enterGame()
            local s,n=C.stats.genStages,C.stats.genSamples
            if s and n and n>0 then
                log(string.format("GEN3PROFILE: %d chunks, average ms biome=%.3f density_surface=%.3f caves=%.3f ores=%.3f decoration=%.3f light_total=%.3f mesh_total=%.3f",n,s[1]*1000/n,s[2]*1000/n,s[3]*1000/n,s[4]*1000/n,s[5]*1000/n,C.stats.light*1000,C.stats.mesh*1000))
            end
            Hud.setVisible(true)
            if LaunchFlag("debughud") and not Hud.debug then Hud.toggleDebug() end
            Inv.setHudVisible(true)
            if LaunchFlag("pause") then Menu.open() end
            P.spawnAt(P.pos.x, P.pos.y, P.pos.z)
            Anim.reset()
            Camera.reset()
            -- Для снимков ночного света: факелы кольцом вокруг игрока.
            if LaunchFlag("torches") then
                for _, d in ipairs({{3, 0}, {-3, 2}, {0, -4}, {2, 4}}) do
                    local x, z = math.floor(P.pos.x) + d[1], math.floor(P.pos.z) + d[2]
                    local y = W.surface(x, z) + 1
                    Act.setBlock(x, y, z, B.byName.torch.id)
                end
            end
            -- Для снимков воды: пруд перед игроком — песчаное дно ступенями
            -- от 1 до 4 блоков, камни на дне, берег на уровне игрока.
            if LaunchFlag("waterdemo") then
                local dx, _, dz = P.lookDir()
                local l = math.sqrt(dx * dx + dz * dz)
                dx, dz = dx / math.max(l, 1e-3), dz / math.max(l, 1e-3)
                local cx, cz = math.floor(P.pos.x + dx * 9), math.floor(P.pos.z + dz * 9)
                local top = math.floor(P.pos.y) - 1
                local water, sand, stone = B.byName.water.id, B.byName.sand.id, B.byName.stone.id
                for x = cx - 7, cx + 7 do
                    for z = cz - 7, cz + 7 do
                        local r = math.sqrt((x - cx) ^ 2 + (z - cz) ^ 2)
                        if r <= 7 then
                            local depth = math.max(1, math.min(4, math.floor((7.5 - r) * 0.6)))
                            for y = top + 4, top + 1, -1 do
                                if W.get(x, y, z) ~= 0 then Act.setBlock(x, y, z, 0) end
                            end
                            Act.setBlock(x, top - depth, z, ((x * 7 + z * 13) % 11 == 0) and stone or sand)
                            for y = top - depth + 1, top do Act.setBlock(x, y, z, water) end
                        end
                    end
                end
            end
            if LaunchFlag("openinv") then Inv.toggleScreen(LaunchFlag("opentable") and 3 or 2) end
            -- Для снимков: рецепт кирки в сетке верстака и трещина нужной стадии.
            if LaunchFlag("craftdemo") then
                local pl, st = B.byName.planks.id, B.byName.stick.id
                Inv.grid = {{id = pl, n = 1}, {id = pl, n = 1}, {id = pl, n = 1}, nil, {id = st, n = 1}, nil, nil, {id = st, n = 1}}
            end
            if LaunchArg("crack") and LaunchArg("crack") ~= "" then Act.forceCrack = tonumber(LaunchArg("crack")) end
            -- Для снимков: выпавшее бревно и кирка перед игроком.
            if LaunchFlag("dropdemo") then
                local dx, _, dz = P.lookDir()
                local x, z = P.pos.x + dx * 3.5, P.pos.z + dz * 3.5
                Drops.spawn(B.byName.log.id, 1, x, P.pos.y + 0.6, z, 0, 0, 0)
                Drops.spawn(B.byName.stone_pickaxe.id, 1, x + dz * 0.5, P.pos.y + 0.6, z - dx * 0.5, 0, 0, 0)
            end
            -- Для снимков и проверки свиньи: стадо перед игроком (двое взрослых,
            -- поросёнок), в рюкзаке — морковь, морковь на удочке, мечи, свинина.
            if LaunchFlag("pigdemo") then
                local Pig = require "pig"
                local dx, _, dz = P.lookDir()
                for i, d in ipairs({{4, 0, 0}, {5, 1.5, 0}, {4.5, -1.5, -24000}}) do
                    local x = math.floor(P.pos.x + dx * d[1] - dz * d[2]) + 0.5
                    local z = math.floor(P.pos.z + dz * d[1] + dx * d[2]) + 0.5
                    local y = W.surface(math.floor(x), math.floor(z)) + 1
                    Pig.spawn(x, y, z, (-P.yaw + i * 25) % 360, d[3])
                end
                for _, k in ipairs({{"carrot", 64}, {"carrot_on_a_stick", 1}, {"wood_sword", 1}, {"diamond_sword", 1},
                                    {"porkchop_raw", 16}, {"porkchop_cooked", 16}}) do
                    Inv.add(B.byName[k[1]].id, k[2])
                end
            end
            -- Для снимков пшеницы: поле 9×9 перед игроком с водой в середине
            -- (как у 1.7.10 — вода увлажняет всё поле), ряды всех стадий 0..7,
            -- сухая грядка с краю; мотыги, семена, костная мука в рюкзаке.
            if LaunchFlag("farmdemo") then
                local Cr = require "crops"
                local dx, _, dz = P.lookDir()
                local fx, fz = math.floor(P.pos.x + dx * 7), math.floor(P.pos.z + dz * 7)
                local fy = W.surface(fx, fz)
                for i = -4, 4 do
                    for j = -4, 4 do
                        local x, z = fx + i, fz + j
                        for y = fy + 1, fy + 4 do Act.setBlock(x, y, z, 0) end
                        Act.setBlock(x, fy, z, (i == 0 and j == 0) and 11 or Cr.FARMLAND, 7)
                        if not (i == 0 and j == 0) and i > -4 then
                            Act.setBlock(x, fy + 1, z, Cr.WHEAT, math.min(7, i + 3))
                        end
                    end
                end
                -- Сухая грядка без воды рядом — в шаге за полем.
                Act.setBlock(fx - 6, fy, fz, Cr.FARMLAND, 0)
                Act.setBlock(fx - 6, fy + 1, fz, 0)
                for _, k in ipairs({{"wood_hoe", 1}, {"stone_hoe", 1}, {"iron_hoe", 1}, {"gold_hoe", 1}, {"diamond_hoe", 1},
                                    {"wheat_seeds", 64}, {"bone_meal", 64}, {"wheat", 16}}) do
                    Inv.add(B.byName[k[1]].id, k[2])
                end
            end
            -- Для снимков сундука: одиночный и двойной перед игроком (оба —
            -- лицом к нему), в одиночном — предметы; сундуки в рюкзаке.
            -- chestopen=1 — сразу открыть окно одиночного, =2 — двойного.
            if LaunchFlag("chestdemo") then
                local Ch = require "chest"
                local dx, _, dz = P.lookDir()
                local function put(fw, side)
                    local x = math.floor(P.pos.x + dx * fw - dz * side)
                    local z = math.floor(P.pos.z + dz * fw + dx * side)
                    local y = W.surface(x, z) + 1
                    for yy = y, y + 2 do Act.setBlock(x, yy, z, 0) end
                    local meta, pair = Ch.placeMeta(x, y, z, P.yaw)
                    Act.setBlock(x, y, z, Ch.ID, meta)
                    Ch.placed(x, y, z, meta, pair, Act.setBlock)
                    return x, y, z
                end
                local sx, sy, sz = put(3, -2)
                local d1x, d1y, d1z = put(3, 1)
                put(3, 2)
                local c = Ch.at(sx, sy, sz)
                c.slots[1] = {id = B.byName.diamond.id, n = 12}
                c.slots[5] = {id = B.byName.iron_pickaxe.id, n = 1, wear = 80}
                c.slots[14] = {id = B.byName.wheat.id, n = 64}
                c.slots[27] = {id = B.byName.torch.id, n = 33}
                Ch.at(d1x, d1y, d1z).slots[10] = {id = B.byName.cobblestone.id, n = 64}
                Inv.add(B.byName.chest.id, 8)
                local open = LaunchArg("chestopen")
                if open == "1" then Ch.open(sx, sy, sz) elseif open == "2" then Ch.open(d1x, d1y, d1z) end
            end
            -- Для снимков пары: двойные сундуки со всех четырёх сторон от игрока,
            -- все лицом к нему (по X — на север и юг, по Z — на запад и восток);
            -- chestlid=1 — крышки всех сундуков открыты (без окна).
            if LaunchFlag("chestgrid") then
                local Ch = require "chest"
                local px, pz = math.floor(P.pos.x), math.floor(P.pos.z)
                local fy = math.floor(P.pos.y) - 1
                -- Ровная площадка 13×13 из камня, над ней воздух — чтобы рельеф не прятал пары.
                for x = px - 6, px + 6 do
                    for z = pz - 6, pz + 6 do
                        Act.setBlock(x, fy, z, B.byName.stone.id)
                        for yy = fy + 1, fy + 5 do
                            if W.get(x, yy, z) ~= 0 then Act.setBlock(x, yy, z, 0) end
                        end
                    end
                end
                for _, c in ipairs({{0, -4, 1, 0, 0}, {0, 4, 1, 0, 180}, {-4, 0, 0, 1, 90}, {4, 0, 0, 1, -90}}) do
                    for k = 0, 1 do
                        local x, z = px + c[1] + c[3] * k, pz + c[2] + c[4] * k
                        local meta, pair = Ch.placeMeta(x, fy + 1, z, c[5])
                        Act.setBlock(x, fy + 1, z, Ch.ID, meta)
                        Ch.placed(x, fy + 1, z, meta, pair, Act.setBlock)
                    end
                end
            end
            if LaunchFlag("chestlid") then
                for _, c in pairs(require("chest").list) do c.users = 1 end
            end
            -- Для проверки F2: снимок через 3 с, ещё через 2 с — кадр с надписью в чате.
            if LaunchFlag("shotdemo") then shotDemo = 0 end
            if (LaunchArg("shotat") or "") ~= "" then shotAt = {t = 0, at = tonumber(LaunchArg("shotat"))} end
            if (LaunchArg("hold") or "") ~= "" and B.byName[LaunchArg("hold")] then
                for i = 1, 36 do
                    local s = Inv.slots[i]
                    if s and s.id == B.byName[LaunchArg("hold")].id and i <= 9 then Inv.select(i) end
                end
            end
            Act.forcePlace = LaunchFlag("forceuse")
            -- Держать ПКМ столько секунд и отпустить (выстрел из лука).
            useFor = tonumber(LaunchArg("usefor") or "")
            if useFor then Act.forcePlace = true end
            Act.forceSwing = LaunchFlag("forceswing")
            if LaunchArg("slot") and LaunchArg("slot") ~= "" then Inv.select(tonumber(LaunchArg("slot"))) end
            -- Для снимков: печь рядом — руда плавится, уголь горит, окно открыто.
            -- Для снимков чата: --say=текст — сообщение игрока, --chatopen=1 —
            -- открытое поле ввода.
            if (LaunchArg("say") or "") ~= "" then
                local Chat = require "chat"
                Chat.add("<Danze> Hello")
                Chat.add("<" .. Chat.name .. "> " .. LaunchArg("say"))
                if LaunchFlag("chatopen") then Chat.openChat() end
            end
            -- Для снимков: стенка из камня к северу с факелами на трёх сторонах
            -- и одним на полу.
            if LaunchFlag("walltorch") then
                local Tor = require "torch"
                local x, z = math.floor(P.pos.x), math.floor(P.pos.z) - 3
                local y = W.surface(x, z) + 1
                for dy = 0, 2 do for dx = -2, 2 do Act.setBlock(x + dx, y + dy, z - 1, B.byName.planks.id) end end
                for dy = 0, 2 do for dx = -2, 2 do if W.get(x + dx, y + dy, z) ~= 0 then Act.setBlock(x + dx, y + dy, z, 0) end end end
                Act.setBlock(x - 1, y + 1, z, B.byName.torch.id, 3)
                Act.setBlock(x + 1, y + 1, z, B.byName.torch.id, 3)
                Act.setBlock(x, y + 3, z - 1, B.byName.torch.id, 5)
                Act.setBlock(x + 2, y + 1, z - 2, B.byName.torch.id, Tor.metaFor(x + 2, y + 1, z - 2, 1, 0, 0) or 5)
            end
            -- Для снимков: двери к северу — закрытая, открытая, пара с петлями
            -- по разные стороны (вторая открыта).
            if LaunchFlag("doordemo") then
                local D = require "door"
                local x, z = math.floor(P.pos.x), math.floor(P.pos.z) - 3
                local y = W.surface(x, z) + 1
                for dx = -4, 4 do
                    for dy = 0, 3 do Act.setBlock(x + dx, y + dy, z, 0) end
                    Act.setBlock(x + dx, y - 1, z, B.byName.stone.id)
                end
                -- Игрок смотрит на север (−Z): наш yaw 0.
                D.place(Act.setBlock, x - 3, y, z, 0)
                D.place(Act.setBlock, x - 1, y, z, 0)
                D.toggle(Act.setBlock, x - 1, y + 1, z)
                D.place(Act.setBlock, x + 1, y, z, 0)
                D.place(Act.setBlock, x + 2, y, z, 0)
                D.toggle(Act.setBlock, x + 2, y, z)
            end
            -- Для снимков: стена с лестницей и печи, поставленные игроком,
            -- смотревшим с четырёх сторон (лицо — к нему).
            if LaunchFlag("ladderdemo") then
                local Lad = require "ladder"
                local x, z = math.floor(P.pos.x), math.floor(P.pos.z) - 3
                local y = W.surface(x, z) + 1
                for dx = -4, 4 do
                    for dy = 0, 4 do Act.setBlock(x + dx, y + dy, z, 0); Act.setBlock(x + dx, y + dy, z - 1, B.byName.stone.id) end
                end
                for dy = 0, 4 do Act.setBlock(x, y + dy, z, B.byName.ladder.id, Lad.metaFor(x, y + dy, z, 3)) end
                local f = B.byName.furnace.id
                Act.setBlock(x - 3, y, z, f, B.placeMeta(f, 0))     -- смотрел на север — лицо на юг
                Act.setBlock(x + 2, y, z, f, B.placeMeta(f, 90))    -- смотрел на запад — лицо на восток
                Act.setBlock(x + 3, y + 1, z, f, B.placeMeta(f, -90))
            end
            -- Для снимков: люки на стене к северу — внизу, вверху, открытый.
            if LaunchFlag("trapdemo") then
                local Tr = require "trapdoor"
                local x, z = math.floor(P.pos.x), math.floor(P.pos.z) - 3
                local y = W.surface(x, z) + 1
                for dx = -4, 4 do
                    for dy = 0, 3 do Act.setBlock(x + dx, y + dy, z, 0); Act.setBlock(x + dx, y + dy, z - 1, B.byName.stone.id) end
                end
                -- Клик по южной грани стены (сторона 3): люк в клетке перед ней.
                Act.setBlock(x - 2, y, z, Tr.id(), Tr.metaFor(x - 2, y, z, 3, 0.2))
                Act.setBlock(x, y + 1, z, Tr.id(), Tr.metaFor(x, y + 1, z, 3, 0.8))
                local Lad = require "ladder"
                for dy=0,1 do Act.setBlock(x+2,y+dy,z,B.byName.ladder.id,Lad.metaFor(x+2,y+dy,z,3)) end
                Act.setBlock(x + 2, y+2, z, Tr.id(), Tr.metaFor(x + 2, y+2, z, 3, 0.2) | 4)
                Inv.add(Tr.id(), 2)
                Inv.add(B.byName.wooden_door.id, 3)
            end
            -- Для снимков: осколки разрушаемого блока перед игроком (каждые 0.4 с).
            if LaunchFlag("digdemo") then
                require("particles").demo = {x = math.floor(P.pos.x), y = W.surface(math.floor(P.pos.x),
                    math.floor(P.pos.z) - 3) + 1, z = math.floor(P.pos.z) - 3, t = 0}
            end
            -- Для снимков: все породы деревьев из саженцев в ряд к северу (−Z).
            if LaunchFlag("treedemo") then
                local Pl = require "plants"
                local kinds = {"oak", "birch", "spruce", "jungle", "acacia", "dark_oak", "spruce", "jungle"}
                for i, kind in ipairs(kinds) do
                    local x, z = math.floor(P.pos.x + (i - 4.5) * 9), math.floor(P.pos.z) - 22
                    local y = W.surface(x, z) + 1
                    local two = i >= 6
                    local sid = B.byName[kind .. "_sapling"].id
                    for _, d in ipairs(two and {{0, 0}, {1, 0}, {0, 1}, {1, 1}} or {{0, 0}}) do
                        Act.setBlock(x + d[1], y - 1, z + d[2], B.byName.grass.id)
                        Act.setBlock(x + d[1], y, z + d[2], sid)
                    end
                    for _ = 1, 30 do if Pl.growTree(x, y, z) then break end end
                end
            end
            if LaunchFlag("furnacedemo") then
                local dx, _, dz = P.lookDir()
                local x, z = math.floor(P.pos.x + dx * 2.5), math.floor(P.pos.z + dz * 2.5)
                local y = W.surface(x, z) + 1
                Act.setBlock(x, y, z, B.byName.furnace.id)
                local f = Furn.at(x, y, z)
                f.slots[1] = {id = B.byName.iron_ore.id, n = 5}
                f.slots[2] = {id = B.byName.coal.id, n = 3}
                f.slots[3] = {id = B.byName.iron_ingot.id, n = 2}
                f.burn, f.burnMax, f.cook = 50, 80, 6
                Inv.openFurnace(f)
            end
            local n = 0
            for _ in pairs(W.chunks) do n = n + 1 end
            log(string.format("SAGE Craft: world ready, %d chunks (generation %.2f s, light %.2f s, meshes %.2f s)",
                n, C.stats.gen, C.stats.light, C.stats.mesh))
        end
        Sky.update(dt, P)
        placeCamera()
        return
    end

    -- Нагрузочный прогон (--stress=1): игрок летит по прямой (10 блоков/с),
    -- мир догенерируется — с --profile=1 журнал показывает, что дорожает.
    if LaunchFlag("stress") then
        P.flying = true
        P.pos.x = P.pos.x + 10 * dt
        P.pos.y = math.max(P.pos.y, W.surface(math.floor(P.pos.x), math.floor(P.pos.z)) + 6)
    end
    -- Долгий прогон (--soak=1): игрок ходит по кругу радиусом 40 блоков
    -- (4.3 блока/с, как шаг), сутки идут — с --profile=1 журнал показывает,
    -- что растёт за время игры (объекты, меши, память).
    if LaunchFlag("soak") then
        soakT = (soakT or 0) + dt
        soakC = soakC or {P.pos.x, P.pos.z}
        local a = soakT * 4.3 / 40
        P.flying = true
        P.pos.x, P.pos.z = soakC[1] + math.cos(a) * 40, soakC[2] + math.sin(a) * 40
        P.pos.y = W.surface(math.floor(P.pos.x), math.floor(P.pos.z)) + 3
    end
    if useFor then
        useFor = useFor - dt
        if useFor <= 0 then Act.forcePlace = false; useFor = nil end
    end
    if shotAt then
        shotAt.t = shotAt.t + dt
        if shotAt.t >= shotAt.at then
            game.screenshot("screenshots/" .. (LaunchArg("shotname") or "shot") .. ".png")
            shotAt = nil
            if LaunchFlag("quit") then quitAfterShot = 3 end
        end
    end
    if quitAfterShot then quitAfterShot = quitAfterShot - 1; if quitAfterShot <= 0 then game.Quit() end end
    if shotDemo then
        local was = shotDemo
        shotDemo = shotDemo + dt
        if was < 3 and shotDemo >= 3 then takeScreenshot() end
        if was < 5 and shotDemo >= 5 then game.screenshot("screenshots/shotdemo_chat.png"); shotDemo = nil end
    end

    if WasActionPressed("Screenshot") then takeScreenshot() end
    if Menu.active and not Coop.active() then
        -- Stream the new distance without advancing gameplay when paused.
        if C._r ~= C.radius or not C._settled then
            Prof.run("chunks",C.update,P.pos.x,P.pos.z,C.budgetMs)
            Sky.update(0,P)
        end
        Menu.update(dt)
        local held = Inv.current()
        local off=Inv.current("off")
        Avatar.update(dt,P,thirdPerson~=0,held and held.id or 0,off and off.id or 0)
        Hand.update(dt, thirdPerson == 0 and not hideHud, P, held and held.id or 0, Menu.options.viewBobbing)
        placeCamera()
        return
    end
    -- Экран загрузки гаснет уже поверх мира: меню не активно, но довести
    -- растворение надо (иначе он остаётся на экране навсегда).
    if Menu.fading() then Menu.update(dt) end

    local lanMenuWasActive=Menu.active
    if Menu.active and Coop.active() then Menu.update(dt) end
    -- Чат: открыт — клавиши его (буквы, Enter, Esc), игра стоит на месте.
    local Chat = require "chat"
    Chat.update(dt)
    local chatting = Chat.isOpen() or Chat.justClosed
    if not chatting and not Inv.screenOpen and WasActionPressed("Chat") then
        Act.cancelHandUse()
        Chat.openChat()
        chatting = true
    end

    if not chatting and not lanMenuWasActive then
        if WasActionPressed("Inventory") then Act.cancelHandUse();Inv.toggleScreen() end
        if WasActionPressed("Pause") then
            if Inv.screenOpen then
                Inv.toggleScreen()
            else
                Act.cancelHandUse()
                Menu.open()
                Prof.frameEnd(dt)
                return
            end
        end
        if Act.openTable then
            Act.openTable = false
            if not Inv.screenOpen then Inv.toggleScreen(3) end
        end
        if Act.openFurnace then
            local p = Act.openFurnace
            Act.openFurnace = nil
            Inv.openFurnace(Furn.at(p.x, p.y, p.z))
        end
        if WasActionPressed("View") then thirdPerson = (thirdPerson + 1) % 3 end
        if WasActionPressed("Debug") then Hud.toggleDebug() end
        if WasActionPressed("Hide HUD") then
            hideHud = not hideHud
            Hud.setVisible(not hideHud)
            Inv.setHudVisible(not hideHud)
            Chat.setHudVisible(not hideHud)
            Act.hideOutline = hideHud
        end
        if WasActionPressed("Skin") then Avatar.nextSkin() end
    end

    local inp
    if Inv.screenOpen or chatting or Menu.active or lanMenuWasActive then
        inp = {forward = 0, strafe = 0}
    else
        inp = Auto.active and Auto.input(dt) or readInput()
        local look = GetMouseDelta()
        if IsMouseCaptured() then P.look(look.x, MOUSE_INVERT and -look.y or look.y, MOUSE_SENS) end
        for i = 1, 9 do
            if WasActionPressed("Slot " .. i) then Inv.select(i) end
        end
        if WasActionPressed("Swap Off Hand") then
            Act.cancelHandUse()
            Inv.swapOffhand()
        end
        local wheel = GetScrollDelta()
        if wheel ~= 0 then Inv.select(((Inv.selected - 1 - (wheel > 0 and 1 or -1)) % 9) + 1) end
    end

    CoopGame.input=inp
    -- Пока предмет используется (едят, пьют, натягивают лук, держат блок),
    -- шаг ×0.2 и бег сбит (EntityPlayerSP.onLivingUpdate).
    if Anim.use then
        inp.forward, inp.strafe = inp.forward * 0.2, inp.strafe * 0.2
        inp.sprintPressed = false
        P.sprinting = false
    end
    if Coop.guest() and CoopGame.awaitHost then motionDt=0 end
    local walkedBefore = P.walkDist
    local heldNow = Inv.current()
    local heldNowId, heldNowSlot = heldNow and heldNow.id or 0, Inv.selected
    Anim.prepare(P, heldNowId, heldNowSlot)
    Prof.run("player", P.advance, inp, motionDt, function(fall)
        local p = P.pos
        require("crops").fallenUpon(math.floor(p.x), math.floor(p.y - 0.2), math.floor(p.z), fall)
        require("hurt").fall(fall)
    end, function(player, dx, dz)
        Anim.simulationTick(player, heldNowId, heldNowSlot, heldNow)
        Anim.tickOff(Inv.current("off"))
        local u=Anim.use or Anim.offUse
        Camera.tick(player,u and u.action=="bow" and u.max-u.count or nil)
        Ore.walk(player, dx, dz)
        WaterFx.tick(player,dx,dz)
        if not Coop.guest() then Prof.run("fluid",Fluid.step,64,.0015) end
    end)
    Prof.run("anim", Anim.present, P, dt, P.renderFraction())
    -- Шаги — как у 1.7.10: путь по земле копится с множителем 0.6, звук —
    -- при каждом переходе через целое (то есть раз в 1/0.6 блока); в воде
    -- и в полёте тихо. Материал — у блока под ногами.
    if P.onGround and not P.flying and not P.inWater then
        local before, after = math.floor(walkedBefore * 0.6), math.floor(P.walkDist * 0.6)
        if after > before then
            local fx, fy, fz = math.floor(P.pos.x), math.floor(P.pos.y - 0.2), math.floor(P.pos.z)
            local snow=B.byName.snow_layer.id
            local below=W.get(fx,fy,fz)
            local upper=W.get(fx,fy+1,fz)
            Snd.step(upper==snow and snow or below, P.pos.x, P.pos.y, P.pos.z)
        end
    end
    require("hurt").update(dt)
    local streamStart=Time.clock()
    Prof.run("chunks", C.update, P.pos.x, P.pos.z, C.budgetMs)
    -- Блоки рядом с игроком — в физику движка (луч прицела, удары частиц).
    Prof.run("colliders", Col.update, P.pos.x, P.pos.y, P.pos.z, 1)

    if not Menu.active and not lanMenuWasActive and not Inv.screenOpen and not chatting then Prof.run("interact", Act.update, dt, Auto.active and Auto.actions() or nil) end
    if Coop.guest() then
        Drops.update(dt);require("pig").update(dt,P);require("zombie").update(dt,P)
    end
    if not Coop.guest() then
    Prof.run("drops", Drops.update, dt)
    Prof.run("pigs", require("pig").update, dt, P)
    Prof.run("zombies", require("zombie").update, motionDt, P)
    Prof.run("crops", require("crops").update, dt, P)
    Prof.run("chests", require("chest").update, dt)
    end
    require("needle").update(dt, P)
    Prof.run("particles", require("particles").update, dt)
    if not Coop.guest() then
    Prof.run("falling", Fall.update, dt)
    Prof.run("furnaces", Furn.update, dt)
    Prof.run("plants", require("plants").update, dt)
    Prof.run("torches", require("torch").update, dt, P)
    Prof.run("season", WinterGround.update, motionDt, P, require("weather").snowStrength())
    end
    if Coop.guest() then Fall.update(dt) end
    Prof.run("clouds", Clouds.update, dt, P)
    if not Coop.guest() then
    Prof.run("arrows", Arrows.update, dt, P)
    Prof.run("snowballs",Snowballs.update,motionDt,P)
    end
    if Coop.guest() then Arrows.update(dt,P);Snowballs.update(dt,P) end
    local held = Inv.current()
    local heldId = held and held.id or 0
    local off=Inv.current("off")
    local torch=B.byName.torch.id
    HeldLight.update(P,off and off.id==torch and torch or heldId)
    Map.heldNumber = held and held.id == B.byName.filled_map.id and held.wear or nil
    local offId=off and off.id or 0
    Prof.run("avatar", Avatar.update, dt, P, thirdPerson ~= 0, heldId,offId)
    Avatar.updatePreview(P,heldId,offId)
    Prof.run("hand", Hand.update, dt, thirdPerson == 0 and not hidePlayerHand and not hideHud, P, heldId, Menu.options.viewBobbing)
    local ox, oy, oz, vx, vy, vz, rainEye = placeCamera()
    if not Inv.screenOpen and not chatting then
        Prof.run("herobrine", require("herobrine").update, motionDt, P.pos, xpView, Sky.rain)
    end
    P.canCollectExperience = Hud.health>0
    Prof.run("experience",XP.update,motionDt,P,xpView)
    Prof.run("waterfx",WaterFx.present,dt,rainEye.x,rainEye.y,rainEye.z,P.yaw,P.pitch,thirdPerson==0 and not hideHud)
    Prof.run("sky",Sky.update,dt,P,WaterFx.depth())
    Prof.run("precipitation",Precip.update,motionDt,rainEye.x,rainEye.y,rainEye.z,Sky.rain or 0,
        Time.clock()-streamStart>.004)
    if not Inv.screenOpen and not chatting and not hideHud then
        -- As in the original, purely visual bob/hurt never changes the pick ray.
        Act.drawOutline(ox, oy, oz, vx, vy, vz)
    end
    Prof.run("hud", Hud.update, dt)
    Prof.run("inventory", Inv.update, dt)
    Prof.run("save", Save.tick, dt)
    Auto.update(dt)
    Prof.frameEnd(dt)
end

function OnNetConnected() Coop.connected() end
function OnNetDisconnected() Coop.disconnected() end
function OnClientConnected(id) Coop.clientConnected(id) end
function OnClientDisconnected(id) Coop.clientDisconnected(id) end
function OnNetMessage(name,data,sender) Coop.message(name,data,sender) end
