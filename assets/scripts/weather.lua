-- ---------------------------------------------------------------------------
-- weather.lua — дождь, гроза и молнии по правилам Minecraft 1.7.10.
--
-- World.updateWeather: у дождя и грозы — свои счётчики тиков. Счётчик дошёл
-- до нуля — состояние переключается, новый срок случайный: ясно —
-- 12000..180000 тиков, дождь — 12000..24000, гроза — 3600..15600. Сила
-- (0..1) догоняет состояние на 0.01 за тик, между тиками — по доле тика.
-- Гроза в цветах неба весит thunder·rain (getWeightedThunderStrength).
--
-- Молния (EntityLightningBolt): в грозу (сила > 0.9 при дожде > 0.2) каждый
-- загруженный участок раз в 100000 тиков. Пока у вспышки lightningState ≥ 0,
-- lastLightningBolt = 2; он убывает на 1 за тик — это и есть вспышка неба.
-- ---------------------------------------------------------------------------
local Weather = {}
local Calendar = require "seasoncalendar"
local win, winLast, winterRain, winterCloud, lastRain, lastCloud = 0, 0, 0, 0, 0, 0
local stage, remaining, winterForced = 3, 900, nil
local stateRng = 67421
local snowMode = "auto"

function Weather.getSnowMode() return snowMode end
function Weather.setSnowMode(mode)
    if mode~="on" and mode~="off" and mode~="auto" then return false end
    snowMode=mode
    return true
end

function Weather.snowClimate()
    return snowMode=="on" or Calendar.winter()
end
-- clear, overcast, light snow, blizzard: intensity and independent cloud cover.
local styles = {{0, 0.14}, {0, 0.85}, {0.45, 0.88}, {1, 1}}
local names = {clear=1, cloudy=2, snow=3, blizzard=4, rain=3, thunder=4}
local nextStage = {{2,3,3,4}, {3,3,3,4}, {1,2,3,3,4}, {1,2,3,3,4}}
local winterDuration = {{80,160},{80,200},{900,2000},{400,800}}
local function durationFor(state)
    return winterDuration[state][1], winterDuration[state][2]
end
local function winterRoll(n)
    stateRng = (1664525 * stateRng + 1013904223) & 0xffffffff
    return (stateRng >> 8) % n + 1
end
local function approach(v,t,d) return v<t and math.min(t,v+d) or math.max(t,v-d) end
local function lerp(a,b,p) return a + (b-a)*p end
local function winterTick()
    local active = Calendar.winter()
    winLast = win
    win = approach(win, active and 1 or 0, .02)
    lastRain,lastCloud = winterRain,winterCloud
    if not active then return end
    if winterForced then stage=winterForced
    elseif remaining <= 0 then
        local options=nextStage[stage]
        stage=options[winterRoll(#options)]
        local first,last=durationFor(stage)
        remaining=first+winterRoll(last-first+1)-1
    else remaining=remaining-1 end
    winterRain=approach(winterRain,styles[stage][1],.005)
    winterCloud=approach(winterCloud,styles[stage][2],.004)
end

function Weather.precipKind(biome)
    if biome == "desert" then return nil end
    if Weather.snowClimate() or biome=="snow" then
        if snowMode~="off" then return "snow" end
        return nil
    end
    return "rain"
end

function Weather.winterBlend(partial)
    return snowMode=="on" and 1 or lerp(winLast,win,partial)
end
function Weather.winterCloud(partial)
    return snowMode=="on" and .88 or lerp(lastCloud,winterCloud,partial) * Weather.winterBlend(partial)
end
function Weather.snowStrength(partial)
    partial = partial or 1
    if snowMode=="off" or not Weather.snowClimate() then return 0 end
    return Weather.rainStrength(partial)
end

Weather.raining, Weather.thundering = false, false
Weather.rainTime, Weather.thunderTime = 0, 0
Weather.rain, Weather.prevRain = 0, 0
Weather.thunder, Weather.prevThunder = 0, 0
Weather.lastBolt = 0
local bolts = {}

local function rand(n) return math.random(0, n - 1) end

local function clamp01(v) return v < 0 and 0 or (v > 1 and 1 or v) end

function Weather.rainStrength(partial)
    if snowMode=="on" then return .55 end
    if snowMode=="off" and Calendar.winter() then return 0 end
    local base = lerp(Weather.prevRain, Weather.rain, partial)
    return lerp(base,lerp(lastRain,winterRain,partial),Weather.winterBlend(partial))
end

function Weather.thunderStrength(partial)
    local t = Weather.prevThunder + (Weather.thunder - Weather.prevThunder) * partial
    return t * Weather.rainStrength(partial) * (1 - Weather.winterBlend(partial))
end

-- Вспышка неба 0..0.45 (getSkyColor: lastLightningBolt − доля тика, ×0.45).
function Weather.flash(partial)
    if Weather.lastBolt <= 0 then return 0 end
    return math.min(1, Weather.lastBolt - partial) * 0.45
end

local function strike()
    bolts[#bolts + 1] = {state = 2, living = rand(3) + 1}
end
Weather.strike = strike

-- Один игровой тик. chunks — сколько участков загружено.
function Weather.tick(chunks)
    winterTick()
    if Weather.lastBolt > 0 then Weather.lastBolt = Weather.lastBolt - 1 end

    if Weather.thunderTime <= 0 then
        Weather.thunderTime = Weather.thundering and rand(12000) + 3600 or rand(168000) + 12000
    else
        Weather.thunderTime = Weather.thunderTime - 1
        if Weather.thunderTime <= 0 then Weather.thundering = not Weather.thundering end
    end
    Weather.prevThunder = Weather.thunder
    Weather.thunder = clamp01(Weather.thunder + (Weather.thundering and 0.01 or -0.01))

    if Weather.rainTime <= 0 then
        Weather.rainTime = Weather.raining and rand(12000) + 12000 or rand(168000) + 12000
    else
        Weather.rainTime = Weather.rainTime - 1
        if Weather.rainTime <= 0 then Weather.raining = not Weather.raining end
    end
    Weather.prevRain = Weather.rain
    Weather.rain = clamp01(Weather.rain + (Weather.raining and 0.01 or -0.01))

    -- isThundering / isRaining; по участку — шанс 1/100000 за тик.
    if not Calendar.winter() and Weather.thunderStrength(1) > 0.9 and Weather.rainStrength(1) > 0.2 then
        local n=type(chunks)=="function" and chunks() or chunks
        for _ = 1, n do
            if rand(100000) == 0 then strike() end
        end
    end

    -- EntityLightningBolt.onUpdate: вспышка мигает 1–3 раза.
    for i = #bolts, 1, -1 do
        local b = bolts[i]
        b.state = b.state - 1
        if b.state < 0 then
            if b.living == 0 then
                table.remove(bolts, i)
                b = nil
            elseif b.state < -rand(10) then
                b.living = b.living - 1
                b.state = 1
            end
        end
        if b and b.state >= 0 then Weather.lastBolt = 2 end
    end
end

-- Сразу поставить погоду (проверка снимками, команда): сила — сразу полная.
function Weather.set(kind)
    winterForced = Calendar.winter() and names[kind] or nil
    if winterForced then
        stage = winterForced
        winterRain,winterCloud=styles[stage][1],styles[stage][2]
        lastRain,lastCloud=winterRain,winterCloud
        win,winLast=1,1
    end
    Weather.raining = kind == "rain" or kind == "thunder"
    Weather.thundering = kind == "thunder"
    Weather.rain = Weather.raining and 1 or 0
    Weather.thunder = Weather.thundering and 1 or 0
    Weather.prevRain, Weather.prevThunder = Weather.rain, Weather.thunder
    Weather.rainTime = Weather.raining and rand(12000) + 12000 or rand(168000) + 12000
    Weather.thunderTime = Weather.thundering and rand(12000) + 3600 or rand(168000) + 12000
end

function Weather.save()
    return {snowMode=snowMode,raining = Weather.raining, thundering = Weather.thundering, rainTime = Weather.rainTime,
            thunderTime = Weather.thunderTime, rain = Weather.rain, thunder = Weather.thunder,
            winter={tempo=2,stage=stage,ticks=remaining,rain=winterRain,cloud=winterCloud,rng=stateRng}}
end

function Weather.load(t)
    winterForced = nil
    snowMode="auto"
    if type(t)=="table" then Weather.setSnowMode(t.snowMode) end
    local w = type(t) == "table" and t.winter or nil
    if type(w) ~= "table" then w={} end
    stage = math.max(1,math.min(#styles,math.floor(tonumber(w.stage) or 3)))
    if w.tempo~=2 and stage<3 then stage,w=3,{} end
    local first,last=durationFor(stage)
    remaining=math.max(0,math.min(last,math.floor(tonumber(w.ticks) or first)))
    winterRain=clamp01(tonumber(w.rain) or styles[stage][1])
    winterCloud=clamp01(tonumber(w.cloud) or styles[stage][2])
    stateRng=math.floor(tonumber(w.rng) or 67421) & 0xffffffff
    lastRain,lastCloud=winterRain,winterCloud
    win=Calendar.winter() and 1 or 0
    winLast=win
    if type(t) ~= "table" then return end
    Weather.raining, Weather.thundering = t.raining == true, t.thundering == true
    Weather.rainTime, Weather.thunderTime = t.rainTime or 0, t.thunderTime or 0
    Weather.rain, Weather.thunder = t.rain or 0, t.thunder or 0
    Weather.prevRain, Weather.prevThunder = Weather.rain, Weather.thunder
end

-- Pure climate/persistence check. Only the test clock and private winter state
-- are touched; no world data, game time, or global RNG is changed.
function Weather.selfCheck()
    local getWinter = Calendar.winter
    local save = {win,winLast,winterRain,winterCloud,lastRain,lastCloud,stage,remaining,winterForced,stateRng,snowMode}
    snowMode="auto"
    local active = true
    Calendar.winter = function() return active end
    local ok, why = pcall(function()
        win,winLast,winterRain,lastRain,winterCloud,lastCloud=1,1,0,0,0.14,0.14
        stage,remaining,winterForced,stateRng=1,0,nil,67421
        local seen={}
        for _=1,64 do
            remaining=0
            winterTick()
            seen[stage]=true
        end
        assert(seen[1] and seen[2] and seen[3] and seen[4],"cycle did not reach all four profiles")
        stage,remaining,winterForced,stateRng=3,900,nil,67421
        winterRain,lastRain=styles[3][1],styles[3][1]
        local snowy, dry, maxDry=0,0,0
        for _=1,24000 do
            winterTick()
            if Weather.snowStrength()>=.08 then snowy,dry=snowy+1,0
            else dry=dry+1; maxDry=math.max(maxDry,dry) end
        end
        assert(snowy>=.85*24000 and maxDry<=400,"snow cadence")
        winterForced=4
        for _=1,220 do winterTick() end
        assert(Weather.snowStrength()==1 and Weather.winterCloud(1)==1,"blizzard strength")
        assert(Weather.precipKind("desert")==nil and Weather.precipKind("plains")=="snow","winter biome filter")
        active=false
        for _=1,50 do winterTick() end
        assert(Weather.winterBlend(1)<1e-8 and Weather.snowStrength()==0 and
            Weather.precipKind("plains")=="rain" and Weather.precipKind("snow")=="snow","live thaw")
        assert(Weather.setSnowMode("on") and Weather.precipKind("plains")=="snow" and
            Weather.precipKind("desert")==nil and Weather.snowStrength()>.5,"manual snow")
        assert(Weather.save().snowMode=="on","manual snow persists")
        assert(Weather.setSnowMode("off") and Weather.snowStrength()==0 and
            Weather.precipKind("snow")==nil and Weather.precipKind("plains")=="rain","manual off preserves rain")
        assert(not Weather.setSnowMode("no") and Weather.getSnowMode()=="off","bad mode")
        assert(Weather.setSnowMode("auto") and Weather.precipKind("snow")=="snow","auto restore")
    end)
    win,winLast,winterRain,winterCloud,lastRain,lastCloud,stage,remaining,winterForced,stateRng,snowMode=table.unpack(save,1,11)
    Calendar.winter=getWinter
    return "WINTERWEATHERCHECK: " .. (ok and "PASS four_profiles strength biomes live_thaw" or ("FAIL " .. tostring(why)))
end

return Weather
