-- ---------------------------------------------------------------------------
-- genjob.lua — генерация участка в фоновой задаче движка (tasks.run).
--
-- Исполняется в состоянии Lua воркера, а не в игре: здесь свои экземпляры
-- world и gen, мир воркера пуст. Участок строится тем же G.generate, что и
-- на главном потоке (результат тот же — шум и хэш у воркера те же), и
-- отдаётся копией: верхняя секция и массивы секций 0..top (по 4096 чисел).
-- Сам участок у воркера сразу забывается — память не копится.
-- ---------------------------------------------------------------------------
local W = require "world"
local G = require "gen"

local J = {}
local seeded,activeVersion,activeBiome

function J.build(seedText,cx,cz,version,forced,wirePalette)
    local seed=assert(math.tointeger(tonumber(seedText)),"invalid world seed")
    version=version or G.LEGACY
    forced=forced~="" and forced or nil
    if seeded~=seed or activeVersion~=version or activeBiome~=forced then
        G.init(seed,version,forced)
        seeded,activeVersion,activeBiome=seed,version,forced
    end
    local c = W.newChunk(cx, cz)
    local columns,stage=G.generate(c)
    W.chunks[W.ckey(cx, cz)] = nil
    local secs = {}
    local encode=wirePalette and version>=G.CLASSIC and require("gensection").encode
    for sy=0,c.top do
        local sec=c.sec[sy]
        secs[sy+1]=encode and encode(sec) or sec
    end
    return c.top,secs,columns,c.biomeBytes,c.heightMap,stage
end

return J
