-- Shared skin normalization; the bundled LAN atlas is created once and never rewritten.
local S={}
-- 64×32 -> 64×64 (ImageBufferDownload.parseUserSkin 1.8): прямоугольники
-- {dx1, dy1, dx2, dy2, sx1, sy1, sx2, sy2}; dx1 > dx2 — зеркально по X.
local LEGACY = {
    {24, 48, 20, 52, 4, 16, 8, 20}, {28, 48, 24, 52, 8, 16, 12, 20}, {20, 52, 16, 64, 8, 20, 12, 32},
    {24, 52, 20, 64, 4, 20, 8, 32}, {28, 52, 24, 64, 0, 20, 4, 32}, {32, 52, 28, 64, 12, 20, 16, 32},
    {40, 48, 36, 52, 44, 16, 48, 20}, {44, 48, 40, 52, 48, 16, 52, 20}, {36, 52, 32, 64, 48, 20, 52, 32},
    {40, 52, 36, 64, 44, 20, 48, 32}, {44, 52, 40, 64, 40, 20, 44, 32}, {48, 52, 44, 64, 52, 20, 56, 32},
}
local function upgradeLegacy(src, name)
    local out = texture(name, 64, 64)
    -- Строки холста — снизу вверх: строка картинки r — y = высота − 1 − r.
    local function getP(x, r) return src.get(x, 31 - r) end
    local function setP(x, r, c) out.set(x, 63 - r, c) end
    for r = 0, 63 do
        for x = 0, 63 do setP(x, r, r < 32 and getP(x, r) or Vec4(0, 0, 0, 0)) end
    end
    for _, q in ipairs(LEGACY) do
        local dx1, dy1, dx2, dy2, sx1, sy1 = q[1], q[2], q[3], q[4], q[5], q[6]
        local w, h = math.abs(dx2 - dx1), dy2 - dy1
        for yy = 0, h - 1 do
            for xx = 0, w - 1 do
                local dx = dx1 < dx2 and dx1 + xx or dx1 - 1 - xx
                setP(dx, dy1 + yy, getP(sx1 + xx, sy1 + yy))
            end
        end
    end
    return out
end

function S.normalize(src,name)
    assert(src and src.width==64 and (src.height==32 or src.height==64),"Skin must be 64x32 or 64x64")
    return src.height==32 and upgradeLegacy(src,name) or src
end
local STANDARD="sagecraft_lan_standard_skin"
local standardReady=false
function S.standardName()
    if not standardReady then
        local source=texture.load("assets/skins/steve.png","sagecraft_lan_standard_source")
        local normalized=S.normalize(source,STANDARD)
        if normalized==source then
            normalized=texture(STANDARD,64,64)
            for y=0,63 do for x=0,63 do normalized.set(x,y,source.get(x,y)) end end
        end
        normalized.nearest=true
        normalized.apply()
        standardReady=true
    end
    return STANDARD
end
return S
