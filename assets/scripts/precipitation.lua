-- GPU particle stream for falling precipitation; ordinary particle stream for impacts.
local W, B, Bo = require "world", require "blocks", require "bounds"
local Light, Pf = require "lightmap", require "pfx"
local Weather = require "weather"
local Gen = require "gen"
local Rain = {}

local MAT = "assets/materials/rain.sagemat"
local RADIUS, EXTENT, TICK = 10, 12, 0.05
local GRID, SEASON_BATCH = 4, 1.00
local floor, min, max = math.floor, math.min, math.max
local STREAM = "sagecraft.precipitation"
local build, shown
local deferred=false
-- A shader animates these fixed-size payloads; no per-drop Lua update or object.
local payload = {}
local clock = Time.clock
local footprint = {}
local reach2 = (RADIUS + math.sqrt(2) * (GRID * .5 + .5)) ^ 2
for dz = -EXTENT, EXTENT do
    local row = {}
    for dx = -EXTENT, EXTENT do
        if (dx+.5)^2 + (dz+.5)^2 <= reach2 then row[#row+1]=dx end
    end
    footprint[dz]=row
end
local bx, by, bz, visible, winterMode, meshWinter
local nearby, versions, seasonalVersions, columns = {}, {}, {}, 0
local seasonPending, sinceUpload, uploads = false, 0, 0
local time, elapsed, rng = 0, 0, 185027

local function stopColumn(id)
    return B.solid[id] or B.opaque[id] or B.isLeaves[id] or B.drawKind[id] == 4 or B.drawKind[id] == 13
end

local function surfaceBoxes(id, x, y, z)
    if B.drawKind[id] == 4 then return {{0, 0, 0, 1, W.WATER_SURFACE, 1}} end
    if B.drawKind[id] ~= 12 then return {Bo.render(id, W.meta(x, y, z), x, y, z)} end
    local boxes = Bo.collision(id, W.meta(x, y, z), x, y, z)
    if #boxes > 0 then return boxes end
    return {Bo.FULL}
end

-- Chunk-owned lazy height map. Non-solids such as flowers don't stop rain.
-- The top of a slab/stair is not rounded up to the next voxel.
function Rain.column(x, z)
    local chunk = W.chunk(x // 16, z // 16)
    if not chunk or not chunk.generated then return nil end
    local slot = (x & 15) + 16 * (z & 15)
    local cache = chunk.precipitation
    if not cache then cache = {}; chunk.precipitation = cache end
    if cache[slot] ~= nil then return cache[slot] or nil end
    for sy = chunk.top, 0, -1 do
        local section = chunk.sec[sy]
        if section then
            for ly = 15, 0, -1 do
                local id = section[slot + ly * 256 + 1] & W.ID_MASK
                if id ~= 0 and stopColumn(id) then
                    local y = sy * 16 + ly
                    local boxes = surfaceBoxes(id, x, y, z)
                    local roof = y
                    for _, box in ipairs(boxes) do roof = max(roof, y + box[5]) end
                    local data = {height = roof, blockY = y, boxes = boxes}
                    cache[slot] = data
                    return data
                end
            end
        end
    end
    cache[slot] = false
end

-- Don't invent a splash on the empty side of a partial shape.
function Rain.impactY(column, u, v)
    local height
    for _, b in ipairs(column.boxes) do
        if u >= b[1] and u <= b[4] and v >= b[3] and v <= b[6] then
            height = max(height or 0, column.blockY + b[5])
        end
    end
    return height
end

-- Precipitation type depends on the column's own biome, not the camera's.
-- Biomes do not change when a block edit invalidates the height cache.
function Rain.biome(x, z)
    local chunk=W.chunk(x//16,z//16)
    if not chunk or not chunk.generated then return nil end
    return Gen.biomeAt(x,z)
end

local function buildStream(x, y, z)
    local n = 0
    local deadline = clock() + .0008
    for dz = -EXTENT, EXTENT do
        for _, dx in ipairs(footprint[dz]) do
            local cx, cz = x + dx, z + dz
            local roof = Rain.column(cx, cz)
            local kind = roof and roof.height < y + RADIUS + GRID and Weather.precipKind(Rain.biome(cx,cz))
            if kind then
                local sky, block = Light.levels(cx, max(y, math.ceil(roof.height)), cz)
                local i = n * 6
                payload[i+1],payload[i+2],payload[i+3] = cx+.5,cz+.5,roof.height
                payload[i+4],payload[i+5],payload[i+6] = kind=="snow" and 1 or 0,sky,block
                n = n + 1
            end
        end
        if dz < EXTENT and clock() >= deadline then
            coroutine.yield()
            deadline = clock() + .0008
        end
    end
    columns = n
    if n == 0 then return false end
    fx.ReplaceQuadStream(STREAM, MAT, payload, n)
    uploads = uploads + 1
    return true
end

local function changedChunks(x, z)
    local i, changed = 0, false
    for cz = (z - EXTENT) // 16, (z + EXTENT) // 16 do
        for cx = (x - EXTENT) // 16, (x + EXTENT) // 16 do
            i = i + 1
            local chunk = W.chunk(cx, cz)
            local state = chunk and chunk.generated and chunk or false
            local version = state and state.precipVersion or 0
            local seasonal = state and state.precipSeason or 0
            if seasonalVersions[i] ~= seasonal then
                seasonPending,seasonalVersions[i]=true,seasonal
            end
            if nearby[i] ~= state or versions[i] ~= version then
                changed, nearby[i], versions[i] = true, state, version
            end
        end
    end
    if #nearby > i then
        for j = #nearby, i + 1, -1 do nearby[j], versions[j], seasonalVersions[j] = nil, nil, nil end
        changed = true
    end
    return changed
end

local function random()
    rng = (1664525 * rng + 1013904223) & 0xffffffff
    return rng / 4294967296
end

local function splashes(out, ex, ey, ez, strength)
    local attempts = floor(strength * strength * 100)
    local x0, z0 = floor(ex), floor(ez)
    for _ = 1, attempts do
        local x = x0 + floor(random() * RADIUS) - floor(random() * RADIUS)
        local z = z0 + floor(random() * RADIUS) - floor(random() * RADIUS)
        local column = Rain.column(x, z)
        if column and math.abs(column.height - ey) <= RADIUS
            and Weather.precipKind(Rain.biome(x,z)) == "rain" then
            local u, v = random(), random()
            local y = Rain.impactY(column, u, v)
            if y and (x + u - ex)^2 + (z + v - ez)^2 <= RADIUS * RADIUS then
                local r, g, b = Light.at(Light.levels(x, math.ceil(y), z))
                local vy = 0.1 + 0.16 * random()
                out[#out + 1] = {x=x+u, y=y+0.018, z=z+v,
                    vx=(random() - 0.5) * 0.05, vy=vy, vz=(random() - 0.5) * 0.05,
                    life=5 + floor(vy * 27), size=0.08 + random() * 0.06, frame=19 + floor(random() * 4),
                    r=r, g=g, b=b, a=min(1, strength * 1.4)}
            end
        end
    end
end

local function show(on, force)
    if force or on ~= shown then fx.SetQuadStreamActive(STREAM, on) end
    shown = on
end

function Rain.reset()
    RemoveParticleStream(STREAM)
    build, visible, shown = nil, false, false
    bx, by, bz, visible, winterMode, meshWinter = nil, nil, nil, false, nil, nil
    Pf.clear("rainSplash")
    time, elapsed, nearby, versions, seasonalVersions, columns = 0, 0, {}, {}, {}, 0
    seasonPending,sinceUpload,uploads=false,0,0
    deferred=false
end

function Rain.update(dt, ex, ey, ez, strength, otherWorkHeavy)
    local winter = Weather.snowClimate()
    if winter ~= winterMode then
        winterMode = winter
        if winter then Pf.clear("rainSplash") end
    end
    if strength <= 0 then
        show(false)
        elapsed = 0
        return
    end
    local x,y,z = floor(ex/GRID+.5)*GRID,floor(ey/GRID+.5)*GRID,floor(ez/GRID+.5)*GRID
    sinceUpload=sinceUpload+dt
    local changed = changedChunks(x, z)
    if bx ~= x or by ~= y or bz ~= z or changed or winter ~= meshWinter
        or seasonPending and sinceUpload>=SEASON_BATCH then
        bx, by, bz, meshWinter = x, y, z, winter
        seasonPending,sinceUpload=false,0
        -- Retain the previous geometry while the new coverage is prepared.
        -- Coalesce invalidations during a build, without dropping roof edits.
        if build then
            build.pending = {x, y, z}
        else
            build = {job=coroutine.create(buildStream)}
            build.start = {x, y, z}
        end
    end
    -- Don't stack a precipitation mesh upload on a heavy terrain frame.
    -- Resume at least every other frame so continuous streaming can't starve it.
    if build and otherWorkHeavy and not deferred then
        deferred=true
    elseif build then
        deferred=false
        local start = build.start
        build.start = nil
        local ok, result
        if start then ok, result = coroutine.resume(build.job, table.unpack(start))
        else ok, result = coroutine.resume(build.job) end
        if not ok then error(result) end
        if coroutine.status(build.job) == "dead" then
            visible = result
            show(visible, true)
            local pending = build.pending
            build = pending and {job=coroutine.create(buildStream), start=pending} or nil
        end
    end
    show(visible)
    time = (time + dt) % 256
    if visible then
        SetMaterialParam(MAT, "uEye", Vec3(ex, ey, ez))
        SetMaterialParam(MAT, "uRainTime", time)
        SetMaterialParam(MAT, "uRainStrength", strength)
    end
    if winter then elapsed=0; return end
    elapsed = min(elapsed + dt, TICK * 5)
    if elapsed >= TICK then
        local out = {}
        while elapsed >= TICK do
            elapsed = elapsed - TICK
            splashes(out, ex, ey, ez, strength)
        end
        Pf.spawn("rainSplash", out)
    end
end

function Rain.stats()
    return shown and columns or 0, Pf.count("rainSplash"), uploads, fx.QuadStreamSize(STREAM) * 4
end

return Rain
