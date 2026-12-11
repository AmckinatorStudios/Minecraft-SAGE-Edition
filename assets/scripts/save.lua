-- ---------------------------------------------------------------------------
-- save.lua — сохранение мира: зерно, ПРАВКИ игрока (не весь мир — он
-- восстанавливается из зерна), рюкзак, место игрока, время суток, скин.
-- Пишется раз в SAVE_EVERY секунд и при выходе через --quit автопрогона.
-- --fresh=1 — начать новый мир, не читая сохранение.
-- ---------------------------------------------------------------------------
local S = {}

-- Слот мира выбирает меню (worlds.lua); «world» — сохранение прежних версий.
S.slot = "world"
S.world = {slot = "world", name = "World", folder = "World"}
local SAVE_EVERY = 30
-- A world's generation version is immutable. Never reinterpret saved edits
-- against the vegetation or terrain of a newer world.
S.GEN=4
S.CLASSIC=3
S.LEGACY=2
local timer = 0

function S.load(slot)
    slot=slot or S.slot
    if not HasSave(slot) then return nil end
    local ok, data = pcall(LoadGame, slot)
    if not ok or type(data)~="table" or not math.tointeger(tonumber(data.seed)) then
        return nil,"World could not be read. Original save kept."
    end
    if data.gen~=S.GEN and data.gen~=S.CLASSIC and data.gen~=S.LEGACY then
        return nil,"World uses a different generation version. Original save kept."
    end
    data.seed=math.tointeger(tonumber(data.seed))
    local voxelLimit=(data.gen==S.LEGACY and 128 or 256)*256
    local chunkLimit=data.gen==S.LEGACY and 1<<32 or 1<<44
    -- Ключи правок пишутся строками (JSON), обратно — числами.
    local edits = {}
    local B=require "blocks"
    for k,cells in pairs(type(data.edits)=="table" and data.edits or {}) do
        local ck=tonumber(k)
        if ck and math.type(ck)=="integer" and ck>=0 and ck<chunkLimit and type(cells)=="table" then
            local e={}
            for idx,value in pairs(cells) do
                local i=tonumber(idx)
                if i and math.type(i)=="integer" and i>=0 and i<voxelLimit and math.type(value)=="integer"
                    and value>=0 and value<16384 and (value&1023==0 or B.byId[value&1023]) then
                    e[i]=value
                end
            end
            edits[ck]=e
        end
    end
    data.edits = edits
    return data
end

function S.capture(skipEdits)
    local P = require "player"
    local C = require "chunks"
    local Inv = require "inventory"
    local Sky = require "sky"
    local G = require "gen"
    local Avatar = require "avatar"
    local edits = {}
    for k, cells in pairs(not skipEdits and C.edits or {}) do
        local e = {}
        for idx, id in pairs(cells) do e[tostring(idx)] = id end
        edits[tostring(k)] = e
    end
    return {
        gen = G.version,
        seed = G.version==S.LEGACY and G.seed or tostring(G.seed),
        biome = G.forced,
        spawn = G.version>=S.CLASSIC and {x=require("needle").spawnX,z=require("needle").spawnZ} or nil,
        edits = edits,
        fluids = require("fluid").serialize(),
        inventory = Inv.serialize(),
        pendingInventory = Inv.pending(),
        drops = require("drops").serialize(),
        experience = require("experience").serialize(),
        furnaces = require("furnace").serialize(),
        maps = require("map").serialize(),
        plants = require("plants").save(),
        chests = require("chest").serialize(),
        pigs = require("pig").serialize(),
        pigChunks = require("pig").saveChunks(),
        herobrine = require("herobrine").save(),
        player = {x = P.pos.x, y = P.pos.y, z = P.pos.z, yaw = P.yaw, pitch = P.pitch,
                  food = require("hud").saveFood()},
        time = Sky.time,
        sky = Sky.save(),
        skin = Avatar.skinPath,
        lanPeers = require("coopgame").serialized(),
    }
end
function S.write()
    if S.guest then return true end
    return SaveGame(S.slot,S.capture(),{version=1,meta=require("worlds").meta(S.world)})
end

function S.tick(dt)
    if S.guest or LaunchFlag("nosave") then return end
    timer = timer + dt
    if timer >= SAVE_EVERY then
        timer = 0
        if not S.write() then logError("SAGE Craft: autosave failed for " .. S.slot) end
    end
end

return S
