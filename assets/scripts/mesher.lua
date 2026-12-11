-- ---------------------------------------------------------------------------
-- mesher.lua — меш секции 16×16×16 из клеток мира.
--
-- Рисуются только грани, смотрящие в непрозрачное-не-глухое: внутренность
-- горы не стоит ни одного треугольника. Сглаженный свет — как у
-- renderStandardBlockWithAmbientOcclusion 1.7.10: у каждого угла грани четыре
-- клетки (перед гранью, два ребра, диагональ). Яркость угла — их среднее,
-- причём глухая или совсем тёмная клетка берёт значение клетки перед гранью
-- (getAoBrightness); оба ребра глухие — диагональ не видна, вместо неё
-- ребро. Затенение угла — среднее их getAmbientOcclusionLightValue: 0.2 у
-- глухого блока, 1.0 у остальных.
--
-- Вершина несёт во втором UV-канале (uv2) два уровня света 0..15: неба и
-- блоков (дробные — среднее). Затенение угла — длина нормали: нормаль грани
-- одна на все четыре угла, и её длина между ними меняется ровно линейно, как
-- цвет вершины у оригинала. Сторону грани (верх 1, низ 0.5, X 0.6, Z 0.8)
-- шейдер берёт из направления нормали. Так один и тот же меш верен и днём,
-- и ночью: дневной свет — в световой карте (lightmap.lua).
--
-- Результат — массивы для m.arrays{...}: один вызов на секцию вместо тысяч
-- вызовов по вершине.
-- ---------------------------------------------------------------------------
local W = require "world"
local B = require "blocks"
local Snow = require "snowblock"
local A = require "atlas"

local M = {}
local Shape = require "blockshape"
local Pane = require "pane"
local Fence = require "fence"
local FluidMesh = require "fluidmesh"

local ID_MASK, SKY, BLK = W.ID_MASK, W.SKY_SHIFT, W.BLK_SHIFT
local opaque, drawKind = B.opaque, B.drawKind
local raw = W.raw

-- Грани: нормаль, четыре угла (против часовой снаружи), направления «вдоль u»
-- и «вдоль v» в плоскости грани (для выборки соседей сглаженного света).
local FACES = {
    {n = {0, 1, 0},  c = {{0,1,0},{0,1,1},{1,1,1},{1,1,0}}, tile = "top"},
    {n = {0, -1, 0}, c = {{0,0,0},{1,0,0},{1,0,1},{0,0,1}}, tile = "bottom"},
    {n = {1, 0, 0},  c = {{1,0,0},{1,1,0},{1,1,1},{1,0,1}}, tile = "side"},
    {n = {-1, 0, 0}, c = {{0,0,0},{0,0,1},{0,1,1},{0,1,0}}, tile = "side"},
    {n = {0, 0, 1},  c = {{0,0,1},{1,0,1},{1,1,1},{0,1,1}}, tile = "front"},
    {n = {0, 0, -1}, c = {{0,0,0},{0,1,0},{1,1,0},{1,0,0}}, tile = "side"},
}

-- Сторона оригинала (0 низ, 1 верх, 2 −Z, 3 +Z, 4 −X, 5 +X) у грани FACES.
local FACE_SIDE = {1, 0, 5, 4, 3, 2}

-- UV угла по его координатам: картинка стоит прямо, если смотреть на грань
-- снаружи (на боковых гранях v — это высота, u — «вправо» для смотрящего).
local function faceUV(f, p)
    if f == 1 then return p[1], 1 - p[3]
    elseif f == 2 then return p[1], p[3]
    elseif f == 3 then return 1 - p[3], p[2]
    elseif f == 4 then return p[3], p[2]
    elseif f == 5 then return p[1], p[2]
    else return 1 - p[1], p[2] end
end

-- Заранее: для каждой грани и угла — смещения трёх соседей (ребро, ребро,
-- угол) относительно клетки ПЕРЕД гранью.
for fi, f in ipairs(FACES) do
    f.uv = {}
    f.nb = {}
    for k = 1, 4 do
        local p = f.c[k]
        local u, v = faceUV(fi, p)
        f.uv[k] = {u, v}
        local s = {}
        for axis = 1, 3 do
            if f.n[axis] == 0 then s[#s + 1] = {axis, p[axis] == 0 and -1 or 1} end
        end
        local e1 = {0, 0, 0}; e1[s[1][1]] = s[1][2]
        local e2 = {0, 0, 0}; e2[s[2][1]] = s[2][2]
        f.nb[k] = {e1, e2, {e1[1] + e2[1], e1[2] + e2[2], e1[3] + e2[3]}}
    end
end


-- Смещения в окне (см. widx) одним числом: соседа клетки ищем сложением
-- индексов, а не вызовом функции с тремя координатами — это внутренний цикл
-- мешера, он идёт по каждой видимой грани.
-- Along-grain V always follows the long axis. End-grain uses the
-- ordinary UVs of that face; both signs of an axis use the same image.
local function grainUV(corners,axis,fi)
    local uAxis=(fi<=2 and (axis==1 and 3 or 1)) or 2
    local uv={}
    for k,p in ipairs(corners) do uv[k]={p[uAxis],p[axis]} end
    return uv
end
local logUV={}
for _,axis in ipairs({1,3}) do
    logUV[axis]={}
    for fi,f in ipairs(FACES) do
        if f.n[axis]==0 then
            logUV[axis][fi]=grainUV(f.c,axis,fi)
        end
    end
end
local faceAxis={2,2,1,1,3,3}
local PADc = 18
local function delta(dx, dy, dz) return dx + dz * PADc + dy * PADc * PADc end
for _, f in ipairs(FACES) do
    f.dn = delta(f.n[1], f.n[2], f.n[3])
    f.dnb = {}
    for k = 1, 4 do
        local nb = f.nb[k]
        f.dnb[k] = {delta(nb[1][1], nb[1][2], nb[1][3]), delta(nb[2][1], nb[2][2], nb[2][3]),
                    delta(nb[3][1], nb[3][2], nb[3][3])}
    end
end

-- Окно 18×18×18 вокруг секции: клетки самой секции и слой соседей. Читать
-- соседей через мир на каждой грани было бы втрое дороже — здесь одна
-- выборка на клетку.
local PAD = 18
local win = {}
local function widx(x, y, z) return (x + 1) + (z + 1) * PAD + (y + 1) * PAD * PAD + 1 end

local neighbors={}
local FULL_SKY=15<<SKY
local function fillWindow(cx,sy,cz)
    -- Cache the nine columns once. The Y padding can pull a section above
    -- or below from the same columns; every 16-cell row is contiguous.
    local i=0
    for dz=-1,1 do for dx=-1,1 do
        i=i+1
        neighbors[i]=W.chunk(cx+dx,cz+dz) or false
    end end
    local move=table.move
    local top=sy==W.SECTIONS-1
    for y=-1,16 do
        local sy1=sy+y//16
        local below=y==-1 and sy==0
        local outside=below or y==16 and top
        local base=(y&15)*256+1
        for z=-1,16 do
            local dest=(y+1)*PAD*PAD+(z+1)*PAD+1
            if outside then
                local v=below and 10 or FULL_SKY
                for j=0,17 do win[dest+j]=v end
            else
                local k=z==-1 and 1 or z==16 and 7 or 4
                local left,mid,right=neighbors[k],neighbors[k+1],neighbors[k+2]
                left,mid,right=left and left.sec[sy1],mid and mid.sec[sy1],right and right.sec[sy1]
                local src=base+16*(z&15)
                win[dest]=left and left[src+15] or FULL_SKY
                win[dest+17]=right and right[src] or FULL_SKY
                if mid then move(mid,src,src+15,dest+1,win)
                else for j=1,16 do win[dest+j]=FULL_SKY end end
            end
        end
    end
    -- Avoid retaining voxel data from an unloaded neighbor through scratch.
    for j=1,9 do neighbors[j]=false end
end

-- Новый набор массивов (одна пачка рисования).
local function batch()
    return {position = {}, normal = {}, uv = {}, uv2 = {}, index = {}, n = 0}
end

local function addQuad(b, ox, oy, oz, corners, nrm, uvs, L, tile, flip, ao, tint, grassSide)
    local pos, nor, uv, uv2, idx = b.position, b.normal, b.uv, b.uv2, b.index
    local base = b.n
    local tu, tv, ts = A.tileOrigin(tile)
    local nx, ny, nz = nrm[1], nrm[2], nrm[3]
    -- Keep fractional light in the low four bits of UV2. High bits
    -- carry optional RGB and the flag for a masked grass-side tile.
    local tx = tint and (32 + (tint >> 12) * 16 + (grassSide and 65536 or 0)) or 0
    local ty = tint and (32 + (tint & 0xfff) * 16) or 0
    for k = 1, 4 do
        local p = corners[k]
        local pi = (base + k - 1) * 3
        pos[pi + 1] = ox + p[1]; pos[pi + 2] = oy + p[2]; pos[pi + 3] = oz + p[3]
        local a = ao and ao[k] or 1
        nor[pi + 1] = nx * a; nor[pi + 2] = ny * a; nor[pi + 3] = nz * a
        local ui = (base + k - 1) * 2
        local q = uvs[k]
        uv[ui + 1] = tu + q[1] * ts; uv[ui + 2] = tv + q[2] * ts
        uv2[ui + 1] = L[k * 2 - 1] + tx; uv2[ui + 2] = L[k * 2] + ty
    end
    local ii = #idx
    -- Диагональ квада — та, вдоль которой свет меняется меньше: иначе на
    -- тёмном углу проступает полоса (известная анизотропия затенения).
    if flip then
        idx[ii + 1] = base + 2; idx[ii + 2] = base + 3; idx[ii + 3] = base + 4
        idx[ii + 4] = base + 2; idx[ii + 5] = base + 4; idx[ii + 6] = base + 1
    else
        idx[ii + 1] = base + 1; idx[ii + 2] = base + 2; idx[ii + 3] = base + 3
        idx[ii + 4] = base + 1; idx[ii + 5] = base + 3; idx[ii + 6] = base + 4
    end
    b.n = base + 4
end

local function cellLight(v) return (v >> SKY) & 15, (v >> BLK) & 15 end

-- Свет и затенение четырёх углов грани — в общие буферы LB (небо, блоки —
-- по углам подряд) и AOB: новая таблица на каждую грань стоила бы мешеру
-- сборщика мусора больше, чем сам подсчёт.
local LB = {0, 0, 0, 0, 0, 0, 0, 0}
local AOB = {1, 1, 1, 1}
-- Свет клетки для угла: глухая клетка света не несёт (0), а нулевая
-- яркость заменяется клеткой перед гранью — так у оригинала (getAoBrightness).
local function lightOr(v, solid, s0, b0)
    local s, b = (v >> SKY) & 15, (v >> BLK) & 15
    if solid or (s == 0 and b == 0) then return s0, b0 end
    return s, b
end

local function cornerLights(f, wi)
    local fi = wi + f.dn
    local front = win[fi]
    local s0, b0 = (front >> SKY) & 15, (front >> BLK) & 15
    local aoF = opaque[front & ID_MASK] and 0.2 or 1
    local dnb = f.dnb
    for k = 1, 4 do
        local d = dnb[k]
        local v1, v2, vc = win[fi + d[1]], win[fi + d[2]], win[fi + d[3]]
        local o1, o2, oc = opaque[v1 & ID_MASK], opaque[v2 & ID_MASK], opaque[vc & ID_MASK]
        -- Оба ребра глухие — угол закрыт, вместо диагонали берётся ребро.
        if o1 and o2 then vc, oc = v1, o1 end
        local s1, b1 = lightOr(v1, o1, s0, b0)
        local s2, b2 = lightOr(v2, o2, s0, b0)
        local sc, bc = lightOr(vc, oc, s0, b0)
        local sky, blk = s0 + s1 + s2 + sc, b0 + b1 + b2 + bc
        LB[k * 2 - 1] = sky / 4
        LB[k * 2] = blk / 4
        AOB[k] = (aoF + (o1 and 0.2 or 1) + (o2 and 0.2 or 1) + (oc and 0.2 or 1)) / 4
    end
    local a = (LB[1] + LB[2]) * AOB[1] + (LB[5] + LB[6]) * AOB[3]
    local c = (LB[3] + LB[4]) * AOB[2] + (LB[7] + LB[8]) * AOB[4]
    return a < c
end

-- Должна ли грань блока id рисоваться против соседа nid.
local function faceVisible(id, kind, nid)
    if nid == 0 then return true end
    if opaque[nid] then return false end
    local nk = drawKind[nid]
    if kind == 4 then return nk ~= 4 and nid ~= 29 end      -- вода: только к не-воде
    if nk == 3 or nk == 5 or nk == 4 then return true      -- рядом растение, факел, вода
    end
    if kind == 2 and nid == id and B.byId[id].name ~= "leaves" and B.byId[id].name ~= "birch_leaves" then
        return false                                       -- стекло к стеклу — без стыка
    end
    return true
end

local CROSS = {
    {{0.15,0,0.15},{0.85,0,0.85},{0.85,1,0.85},{0.15,1,0.15}},
    {{0.15,0,0.85},{0.85,0,0.15},{0.85,1,0.15},{0.15,1,0.85}},
}
-- The baked 1.9 model rotates the 14.4 px plane by 45 degrees with
-- rescaling. Each diagonal therefore reaches 0.05..0.95 along X and Z.
local CROSS_19 = {
    {{.05,0,.05},{.95,0,.95},{.95,1,.95},{.05,1,.05}},
    {{.05,0,.95},{.95,0,.05},{.95,1,.05},{.05,1,.95}},
}
local CROSS_UV = {{0, 0}, {1, 0}, {1, 1}, {0, 1}}

-- Факел — столбик 2/16 × 10/16, текстура — его середина.
local T0, T1, TH = 7 / 16, 9 / 16, 10 / 16

local LT = {0, 0, 0, 0, 0, 0, 0, 0}
local function flatLight(v, own)
    local s, l = cellLight(v)
    if own and l < own then l = own end
    for k = 1, 4 do LT[k * 2 - 1] = s; LT[k * 2] = l end
    return LT
end

local REED_CROSS={
    {{.125,0,.125},{.875,0,.875},{.875,1,.875},{.125,1,.125}},
    {{.125,0,.875},{.875,0,.125},{.875,1,.125},{.125,1,.875}},
}
-- Both windings are baked once; dense plant sections do not allocate
-- reversed corner/UV tables per plant during every remesh.
local function doubleSidedCross(planes)
    local quads={}
    for _,q in ipairs(planes) do
        quads[#quads+1]=q
        quads[#quads+1]={q[4],q[3],q[2],q[1]}
    end
    return quads
end
CROSS,CROSS_19,REED_CROSS=doubleSidedCross(CROSS),doubleSidedCross(CROSS_19),doubleSidedCross(REED_CROSS)
local CROSS_BACK_UV={CROSS_UV[4],CROSS_UV[3],CROSS_UV[2],CROSS_UV[1]}
local PLANT_NORMAL={0,1,0} -- lightmap only; no volume shading on either plane
local function emitCross(b, x, y, z, v, tile, reeds, tint, modern)
    local lt = flatLight(v)
    for i, q in ipairs(reeds and REED_CROSS or modern and CROSS_19 or CROSS) do
        addQuad(b, x, y, z, q, PLANT_NORMAL, i%2==1 and CROSS_UV or CROSS_BACK_UV, lt, tile, false, nil, tint)
    end
end

-- Посевы — RenderBlocks.renderBlockCropsImpl 1.7.10: четыре плоскости
-- картинки «решёткой» — две вдоль Z на x = 0.25 и 0.75, две вдоль X на
-- z = 0.25 и 0.75, во всю клетку; весь блок опущен на 1/16
-- (renderBlockCrops: y − 0.0625). Свет — своей клетки, без оттенка стороны.
local CROPS = {
    {{0.25, 0, 0}, {0.25, 0, 1}, {0.25, 1, 1}, {0.25, 1, 0}},
    {{0.75, 0, 0}, {0.75, 0, 1}, {0.75, 1, 1}, {0.75, 1, 0}},
    {{0, 0, 0.25}, {1, 0, 0.25}, {1, 1, 0.25}, {0, 1, 0.25}},
    {{0, 0, 0.75}, {1, 0, 0.75}, {1, 1, 0.75}, {0, 1, 0.75}},
}
local function emitCrops(b, x, y, z, v, tiles, lt)
    lt = lt or flatLight(v)
    local stage = math.min(7, (v >> W.META_SHIFT) & 15)
    local tile = tiles.stages and tiles.stages[stage + 1] or tiles.side
    local oy = y - 0.0625
    for _, q in ipairs(CROPS) do
        addQuad(b, x, oy, z, q, {0, 1, 0}, CROSS_UV, lt, tile, false)
        addQuad(b, x, oy, z, {q[4], q[3], q[2], q[1]}, {0, 1, 0}, {CROSS_UV[4], CROSS_UV[3], CROSS_UV[2], CROSS_UV[1]}, lt, tile, false)
    end
end
M.emitCrops = emitCrops

-- Грядка (BlockFarmland, renderStandardBlock по границам 0..15/16): верх
-- опущен на 1/16, у боков срезан верхний ряд пикселей; верх — влажная
-- картинка при влажности > 0 (getIcon по метаданным).
local FARM_TOP = 15 / 16
local function lowered(fi, corners)
    local out, uvs = {}, {}
    for k = 1, 4 do
        local p = corners[k]
        local q = {p[1], p[2] >= 1 and FARM_TOP or p[2], p[3]}
        out[k] = q
        uvs[k] = {faceUV(fi, q)}
    end
    return out, uvs
end

-- Факел — RenderBlocks.renderTorchAtAngle 1.7.10. Четыре плоскости картинки
-- во всю клетку на ±1/16 от оси (палочка — середина картинки, остальное
-- отрезает альфа), низ сдвинут на (dx, dz): у настенного факела основание
-- у стены, верх наклонён наружу. Верх палочки — квадрат 2×2 пикселя
-- картинки (u 7..9, v 6..8) на высоте 0.625, низ — (u 7..9, v 13..15).
-- Метаданные: 1 — опора X−, 2 — X+, 3 — Z−, 4 — Z+, 5 (и 0) — пол:
-- настенный — от (0.5 ∓ 0.1, 0.2, 0.5) с наклоном 0.4.
local function torchQuad(b, x, y, z, corners, uvs, out, lt, tile)
    -- Обход вершин — против часовой снаружи (лицом к out): так плоскость
    -- видна со своей стороны при отсечении задних граней.
    local a, c, d = corners[1], corners[2], corners[3]
    local e1 = {c[1] - a[1], c[2] - a[2], c[3] - a[3]}
    local e2 = {d[1] - a[1], d[2] - a[2], d[3] - a[3]}
    local n = {e1[2] * e2[3] - e1[3] * e2[2], e1[3] * e2[1] - e1[1] * e2[3], e1[1] * e2[2] - e1[2] * e2[1]}
    if n[1] * out[1] + n[2] * out[2] + n[3] * out[3] < 0 then
        corners = {corners[4], corners[3], corners[2], corners[1]}
        uvs = {uvs[4], uvs[3], uvs[2], uvs[1]}
    end
    -- Нормаль — «вверх» (факел без оттенка стороны: renderBlockTorch — цвет 1),
    -- но с долей настоящей нормали грани: движок разворачивает треугольник,
    -- чья нормаль вершин смотрит против геометрической (Mesh FixWinding), и
    -- наклонные плоскости настенного факела с чистым «вверх» вставали к
    -- камере спиной — палочка пропадала. Длина ≥ 1: затенения угла нет.
    -- Низ (грань вниз) так не согласовать — ему нормаль грани.
    local len = math.sqrt(n[1] * n[1] + n[2] * n[2] + n[3] * n[3])
    local f = {n[1] / len, n[2] / len, n[3] / len}
    if f[1] * out[1] + f[2] * out[2] + f[3] * out[3] < 0 then f = {-f[1], -f[2], -f[3]} end
    local nrm = f[2] < -0.5 and f or {f[1] * 0.6, 1.2 + f[2] * 0.6, f[3] * 0.6}
    addQuad(b, x, y, z, corners, nrm, uvs, lt, tile, false)
end

local function emitTorch(b, x, y, z, v, tile)
    local lt = flatLight(v)
    local meta = (v >> W.META_SHIFT) & 15
    local d0, d1, d2 = 0.4, 0.1, 0.2
    local ox, oy, oz, dx, dz = 0, 0, 0, 0, 0
    if meta == 1 then ox, oy, dx = -d1, d2, -d0
    elseif meta == 2 then ox, oy, dx = d1, d2, d0
    elseif meta == 3 then oz, oy, dz = -d1, d2, -d0
    elseif meta == 4 then oz, oy, dz = d1, d2, d0 end
    local cx, cz = 0.5 + ox, 0.5 + oz
    local e = 0.0625
    local h = 0.625
    -- v картинки — сверху (как у оригинала); у плитки атласа — снизу.
    local function V(px) return 1 - px / 16 end
    local u7, u9 = 7 / 16, 9 / 16
    -- Верх.
    local tx, tz = cx + dx * (1 - h), cz + dz * (1 - h)
    torchQuad(b, x, y, z, {{tx - e, oy + h, tz - e}, {tx - e, oy + h, tz + e}, {tx + e, oy + h, tz + e}, {tx + e, oy + h, tz - e}},
              {{u7, V(6)}, {u7, V(8)}, {u9, V(8)}, {u9, V(6)}}, {0, 1, 0}, lt, tile)
    -- Низ.
    torchQuad(b, x, y, z, {{cx + e + dx, oy, cz - e + dz}, {cx + e + dx, oy, cz + e + dz}, {cx - e + dx, oy, cz + e + dz}, {cx - e + dx, oy, cz - e + dz}},
              {{u9, V(13)}, {u9, V(15)}, {u7, V(15)}, {u7, V(13)}}, {0, -1, 0}, lt, tile)
    -- Четыре боковые плоскости во всю картинку.
    local z0, z1, x0, x1 = cz - 0.5, cz + 0.5, cx - 0.5, cx + 0.5
    local full = {{0, 1}, {0, 0}, {1, 0}, {1, 1}}
    torchQuad(b, x, y, z, {{cx - e, oy + 1, z0}, {cx - e + dx, oy, z0 + dz}, {cx - e + dx, oy, z1 + dz}, {cx - e, oy + 1, z1}},
              full, {-1, 0, 0}, lt, tile)
    torchQuad(b, x, y, z, {{cx + e, oy + 1, z1}, {cx + e + dx, oy, z1 + dz}, {cx + e + dx, oy, z0 + dz}, {cx + e, oy + 1, z0}},
              full, {1, 0, 0}, lt, tile)
    torchQuad(b, x, y, z, {{x0, oy + 1, cz + e}, {x0 + dx, oy, cz + e + dz}, {x1 + dx, oy, cz + e + dz}, {x1, oy + 1, cz + e}},
              full, {0, 0, 1}, lt, tile)
    torchQuad(b, x, y, z, {{x1, oy + 1, cz - e}, {x1 + dx, oy, cz - e + dz}, {x0 + dx, oy, cz - e + dz}, {x0, oy + 1, cz - e}},
              full, {0, 0, -1}, lt, tile)
end

-- Дверь — RenderBlocks.renderBlockDoor 1.7.10: шесть граней коробки полотна
-- (door.lua: 3/16 у стороны клетки по состоянию обеих половин). Развёртка —
-- по границам коробки, как у renderFace*: верх и низ — полоска нижней
-- картинки, бока — u по своей оси (у «обратных» граней — в обратную сторону),
-- v = 16 − y·16; зеркальная картинка (IconFlipped) — u → 16 − u. Бока
-- верхней половины — верхняя картинка. Свет грани на границе клетки — из
-- соседней клетки, внутри — из своей; оттенок стороны — по нормали.
-- Сторона оригинала 0..5 → грань FACES (её соседняя клетка).
local DOOR_FACE = {[0] = 2, [1] = 1, [2] = 6, [3] = 5, [4] = 4, [5] = 3}
local function doorLT(v)
    local s, l = cellLight(v)
    return {s, l, s, l, s, l, s, l}
end
-- Коробка блока шестью гранями, как RenderBlocks.renderStandardBlock /
-- renderFace*: развёртка по границам коробки. pick(side) → плитка и
-- зеркалить ли её (IconFlipped); lightOf(side, на_границе) → свет грани.
local function emitBox(b, x, y, z, bx, pick, lightOf, clip)
    local x0, y0, z0, x1, y1, z1 = bx[1], bx[2], bx[3], bx[4], bx[5], bx[6]
    local P = 16
    -- Грань: углы (в долях клетки) и (U, V) оригинала в пикселях 0..16.
    local faces = {
        [0] = {{0, -1, 0}, {{x0, y0, z1}, {x0, y0, z0}, {x1, y0, z0}, {x1, y0, z1}},
               {{x0 * P, z1 * P}, {x0 * P, z0 * P}, {x1 * P, z0 * P}, {x1 * P, z1 * P}}, y0 <= 0},
        [1] = {{0, 1, 0}, {{x1, y1, z1}, {x1, y1, z0}, {x0, y1, z0}, {x0, y1, z1}},
               {{x1 * P, z1 * P}, {x1 * P, z0 * P}, {x0 * P, z0 * P}, {x0 * P, z1 * P}}, y1 >= 1},
        [2] = {{0, 0, -1}, {{x0, y1, z0}, {x1, y1, z0}, {x1, y0, z0}, {x0, y0, z0}},
               {{x1 * P, P - y1 * P}, {x0 * P, P - y1 * P}, {x0 * P, P - y0 * P}, {x1 * P, P - y0 * P}}, z0 <= 0},
        [3] = {{0, 0, 1}, {{x0, y1, z1}, {x0, y0, z1}, {x1, y0, z1}, {x1, y1, z1}},
               {{x0 * P, P - y1 * P}, {x0 * P, P - y0 * P}, {x1 * P, P - y0 * P}, {x1 * P, P - y1 * P}}, z1 >= 1},
        [4] = {{-1, 0, 0}, {{x0, y1, z1}, {x0, y1, z0}, {x0, y0, z0}, {x0, y0, z1}},
               {{z1 * P, P - y1 * P}, {z0 * P, P - y1 * P}, {z0 * P, P - y0 * P}, {z1 * P, P - y0 * P}}, x0 <= 0},
        [5] = {{1, 0, 0}, {{x1, y0, z1}, {x1, y0, z0}, {x1, y1, z0}, {x1, y1, z1}},
               {{z0 * P, P - y0 * P}, {z1 * P, P - y0 * P}, {z1 * P, P - y1 * P}, {z0 * P, P - y1 * P}}, x1 >= 1},
    }
    for side = 0, 5 do
        local f = faces[side]
        local low = not clip and 0 or clip(side,f[4])
        if low and (side<2 or low<y1) then
            local tile, flip = pick(side)
            local uvs = {}
            for k = 1, 4 do
                local u, vv = f[3][k][1], f[3][k][2]
                if side>=2 and f[2][k][2]<low then
                    f[2][k][2]=low
                    vv=P-low*P
                end
                if flip then u = P - u end
                uvs[k] = {u / P, 1 - vv / P}
            end
            addQuad(b, x, y, z, f[2], f[1], uvs, lightOf(side, f[4]), tile, false)
        end
    end
end

-- Surface quads for octant masks, precomputed lazily per mask and face.
-- Faces against occupied octants in the same cell are never emitted.
local patchCache={}
local function shapeFaces(mask)
    if patchCache[mask] then return patchCache[mask] end
    local out={{},{},{},{},{},{}}
    for fi,f in ipairs(FACES) do
        local ax = f.n[1]~=0 and 1 or (f.n[2]~=0 and 2 or 3)
        for y=0,1 do for z=0,1 do for x=0,1 do
            if mask & Shape.bit(x,y,z)~=0 then
                local nx,ny,nz=x+f.n[1],y+f.n[2],z+f.n[3]
                local border=nx<0 or nx>1 or ny<0 or ny>1 or nz<0 or nz>1
                if border or mask & Shape.bit(nx,ny,nz)==0 then
                    local p,uv,w={},{},{}
                    for k,c in ipairs(f.c) do
                        local d={(x+c[1])/2,(y+c[2])/2,(z+c[3])/2}
                        p[k]=d
                        local u,v=faceUV(fi,d);uv[k]={u,v}
                        w[k]={}
                        for j,c0 in ipairs(f.c) do
                            local a=1
                            for axis=1,3 do if axis~=ax then a=a*(c0[axis]==1 and d[axis] or 1-d[axis]) end end
                            w[k][j]=a
                        end
                    end
                    out[fi][#out[fi]+1]={p,uv,w,border and Shape.bit(nx%2,ny%2,nz%2) or 0,Shape.bit(x,y,z)}
                end
            end
        end end end
    end
    patchCache[mask]=out
    return out
end
local sl,sa={},{}

local function drawPatches(b,x,y,z,patches,fi,neighbor,wi,inside,tile,other,firstMask,own,axis,otherAxis,tint,grassSide)
    local f=FACES[fi]
    local sourceLight=own and wi and flatLight(win[wi+f.dn],own)
    local flip=not sourceLight and wi and cornerLights(f,wi)
    local inner=inside and doorLT(inside)
    for _,p in ipairs(patches) do
        if p[4]==0 or neighbor & p[4]==0 then
            local partOther=other and firstMask & p[5]==0
            local partTile=partOther and other or tile
            local grain=axis
            if partOther then grain=otherAxis end
            local uv=p[2]
            if grain and logUV[grain] and logUV[grain][fi] then
                p[6]=p[6] or {}
                p[6][grain]=p[6][grain] or grainUV(p[1],grain,fi)
                uv=p[6][grain]
            end
            if sourceLight then
                addQuad(b,x,y,z,p[1],f.n,uv,sourceLight,partTile,false,nil,tint,grassSide)
            elseif wi and p[4]~=0 then
                for k,a in ipairs(p[3]) do
                    local s,l,o=0,0,0
                    for j=1,4 do
                        s=s+a[j]*LB[j*2-1];l=l+a[j]*LB[j*2];o=o+a[j]*AOB[j]
                    end
                    sl[k*2-1],sl[k*2],sa[k]=s,l,o
                end
                addQuad(b,x,y,z,p[1],f.n,uv,sl,partTile,flip,sa,tint,grassSide)
            else
                addQuad(b,x,y,z,p[1],f.n,uv,inner or {15,0,15,0,15,0,15,0},partTile,false,nil,tint,grassSide)
            end
        end
    end
end
local CACTUS=B.byName.cactus.id
local LIT_ORE=B.byName.lit_redstone_ore.id
local REEDS=B.byName.reeds.id
local function emitCactus(b,x,y,z,wi,tiles,override)
    local box=B.byId[CACTUS].itemBox
    for fi,f in ipairs(FACES) do
        local neighbor=wi and (win[wi+f.dn]&ID_MASK) or 0
        if not (fi<=2 and (neighbor==CACTUS or opaque[neighbor])) then
            local positions,uv={},{}
            for k,p in ipairs(f.c) do
                local q={box[1]+p[1]*(box[4]-box[1]),p[2],box[3]+p[3]*(box[6]-box[3])}
                positions[k]=q
                local u,v=faceUV(fi,q);uv[k]={u,v}
            end
            local flip=wi and cornerLights(f,wi)
            addQuad(b,x,y,z,positions,f.n,uv,wi and LB or {15,0,15,0,15,0,15,0},
                    override or tiles[f.tile],flip,wi and AOB or nil)
        end
    end
end

local function shapeAt(v,x,y,z)
    return Shape.mask(v & ID_MASK,(v >> W.META_SHIFT) & 15,x,y,z,W.get,W.meta)
end
function M.shapeTile(tiles,f,fi,axis)
    if axis then return faceAxis[fi]==axis and tiles.top or tiles.side end
    return tiles[f.tile]
end

function M.shapeItem(id,meta)
    local out=batch()
    local faces=shapeFaces(meta and Shape.mask(id,meta) or Shape.itemMask(B.byId[id]))
    local axis=B.logSlabAxis(id,meta or 0)
    for fi,f in ipairs(FACES) do
        drawPatches(out,0,0,0,faces[fi],fi,0,nil,nil,M.shapeTile(A.blockTiles[id],f,fi,axis),nil,nil,nil,axis)
    end
    return out
end

-- Multipart quads batch alongside all opaque/cutout terrain.
local IRON_BARS=B.byName.iron_bars.id
local function paneCull(channel)
    local id=channel&ID_MASK
    return opaque[id] or drawKind[id]==14 or B.doubleShape[id] and (channel>>W.META_SHIFT)&8~=0
end
local function emitPane(out,x,y,z,id,mask,tiles,light,wi,crack,neighbors)
    local lt=light
    if id==IRON_BARS and not crack then
        -- Sky 0..15; bit 16 is the cutout=0.1 variant of the chunk material.
        lt={}
        for i=1,8 do lt[i]=light[i]+(i%2==1 and 16 or 0) end
    end
    for _,q in ipairs(Pane.geometry(id,mask)) do
        local side=q.cull
        if not side or not wi and not neighbors or
            not paneCull(wi and win[wi+FACES[side].dn] or neighbors[side]) then
            local f=FACES[q.face]
            local base=q.edge and tiles.top or tiles.side
            local uv,lightUV=q.uv,lt
            if crack then
                lightUV,uv={},{}
                local u0,v0,sz=A.tileOrigin(base)
                for i,p in ipairs(q.pts) do
                    uv[i]={faceUV(q.face,p)}
                    lightUV[i*2-1]=16+u0+q.uv[i][1]*sz
                    lightUV[i*2]=v0+q.uv[i][2]*sz
                end
            end
            addQuad(out,x,y,z,q.pts,f.n,uv,lightUV,crack or base,false)
        end
    end
end
-- Inspect an exact baked cell, used by runtime checks as well as the crack overlay.
function M.paneMesh(id,mask,light,neighborData)
    local out=batch()
    emitPane(out,0,0,0,id,mask,A.blockTiles[id],light,nil,nil,neighborData)
    return out
end

local ITEM_LT={15,0,15,0,15,0,15,0}
local function emitFence(out,x,y,z,shape,tile,source,wi,crack)
    local cached={}
    for _,q in ipairs(shape.quads) do
        local f=FACES[q.face]
        local show=true
        if wi and (q.cull or q.rail) then
            local side=q.cull or q.face
            local nv=win[wi+FACES[side].dn]
            local nid=nv&ID_MASK
            show=not opaque[nid] and not (B.doubleShape[nid] and (nv>>W.META_SHIFT)&8~=0)
                and not (q.rail and (Fence.isFence(nid) or Fence.isGate(nid)))
        end
        if show then
            local lt,ao,flip,uv=source,nil,false,q.uv
            if wi then
                if not cached[q.face] then
                    local b=cornerLights(f,wi)
                    cached[q.face]={{table.unpack(LB)},{table.unpack(AOB)},b}
                end
                local c=cached[q.face]
                lt,ao={},{}
                for j,p in ipairs(q.pts) do
                    local sky,block,shade=0,0,0
                    for k,v in ipairs(f.c) do
                        local w=1
                        for a=1,3 do
                            if f.n[a]==0 then w=w*(v[a]==1 and p[a] or 1-p[a]) end
                        end
                        sky=sky+w*c[1][k*2-1];block=block+w*c[1][k*2];shade=shade+w*c[2][k]
                    end
                    -- A recessed surface is still lit by its own open cell,
                    -- even when the cell beyond that side is completely solid.
                    lt[j*2-1]=math.max(source[j*2-1],sky);lt[j*2]=math.max(source[j*2],block);ao[j]=shade
                end
                flip=c[3]
            end
            if crack then
                uv={}
                for i,p in ipairs(q.pts) do uv[i]={faceUV(q.face,p)} end
            end
            addQuad(out,x,y,z,q.pts,f.n,uv,lt,tile,flip,ao)
        end
    end
end
function M.fenceItem(id)
    local out=batch()
    emitFence(out,0,0,0,Fence.item(id),A.blockTiles[id].side,ITEM_LT)
    return out
end

local function emitDoor(b, x, y, z, full, tiles, override, lightOf)
    local D = require "door"
    local top = (full & 8) ~= 0
    emitBox(b, x, y, z, D.box(full), function(side)
        if override then return override, false end
        if side <= 1 then return tiles.side, false end
        return top and tiles.upper or tiles.side, D.flipped(full, side)
    end, lightOf)
end
M.emitDoor = emitDoor

-- Люк (BlockTrapDoor): та же стандартная коробка по метаданным (trapdoor.lua),
-- одна картинка на все грани.
local function emitTrapdoor(b, x, y, z, meta, tile, lightOf)
    emitBox(b, x, y, z, require("trapdoor").box(meta), function() return tile, false end, lightOf)
end

-- Лестница — RenderBlocks.renderBlockLadder 1.7.10: одна плоскость
-- картинки в 0.05 от опоры (f4), во всю клетку, лицом от стены; свет — своей
-- клетки, оттенок 1 (нормаль «вверх» с долей настоящей — см. torchQuad:
-- движок разворачивает треугольник, чья нормаль против геометрической).
local function emitLadder(b, x, y, z, v, tile, lt)
    local meta = (v >> W.META_SHIFT) & 15
    local f4 = 0.05
    local c, uv, n
    -- (u, v) оригинала: min — 0, max — 1 по плитке; v атласа — снизу.
    local u0, u1, vt, vb = 0, 1, 1, 0
    if meta == 5 then
        c = {{f4, 1, 1}, {f4, 0, 1}, {f4, 0, 0}, {f4, 1, 0}}
        uv = {{u0, vt}, {u0, vb}, {u1, vb}, {u1, vt}}; n = {1, 0, 0}
    elseif meta == 4 then
        c = {{1 - f4, 0, 1}, {1 - f4, 1, 1}, {1 - f4, 1, 0}, {1 - f4, 0, 0}}
        uv = {{u1, vb}, {u1, vt}, {u0, vt}, {u0, vb}}; n = {-1, 0, 0}
    elseif meta == 3 then
        c = {{1, 0, f4}, {1, 1, f4}, {0, 1, f4}, {0, 0, f4}}
        uv = {{u1, vb}, {u1, vt}, {u0, vt}, {u0, vb}}; n = {0, 0, 1}
    else
        c = {{1, 1, 1 - f4}, {1, 0, 1 - f4}, {0, 0, 1 - f4}, {0, 1, 1 - f4}}
        uv = {{u0, vt}, {u0, vb}, {u1, vb}, {u1, vt}}; n = {0, 0, -1}
    end
    addQuad(b, x, y, z, c, {n[1] * 0.6, 1.2, n[3] * 0.6}, uv, lt or flatLight(v), tile, false)
end

-- Меш секции: две пачки — глухое+вырез (один материал с отбрасыванием по
-- альфе) и жидкость (полупрозрачный материал).
local fluidEpoch=0
local cornerEpoch, cornerValue, biomeEpoch, biomeValue = {},{},{},{}
local function waterRaw(x,y,z) return win[widx(x,y,z)] end
local function waterCorner(x,y,z)
    local i=widx(x,y,z)
    if cornerEpoch[i]~=fluidEpoch then
        cornerEpoch[i]=fluidEpoch
        cornerValue[i]=FluidMesh.corner(waterRaw,x,y,z)
    end
    return cornerValue[i]
end
local biomeCX,biomeCZ=0,0
local GRASS=B.byName.grass.id
local BIRCH_LEAVES=B.byName.birch_leaves.id
local PINE_LEAVES=B.byName.spruce_leaves.id
local climate, gen
local climateEpoch, climateValue = {}, {}
local grassEpoch, grassValue, leafEpoch, leafValue = {},{},{},{}
local function climateAt(x,z)
    local i=(x+1)+(z+1)*18+1
    if climateEpoch[i]~=fluidEpoch then
        climateEpoch[i]=fluidEpoch
        climateValue[i]=climate[gen.biomeAt(biomeCX+x,biomeCZ+z)] or climate.plains
    end
    return climateValue[i]
end
local function smoothTint(x,z,leaves)
    local i=x+16*z+1
    local epochs, values, channel = grassEpoch, grassValue, "grassRGB"
    if leaves then epochs,values,channel = leafEpoch,leafValue,"foliageRGB" end
    if epochs[i]~=fluidEpoch then
        local r,g,b=0,0,0
        for dz=-1,1 do for dx=-1,1 do
            local rgb=climateAt(x+dx,z+dz)[channel]
            r=r+(rgb>>16)
            g=g+((rgb>>8)&255)
            b=b+(rgb&255)
        end end
        epochs[i],values[i]=fluidEpoch,((r//9)<<16)|((g//9)<<8)|(b//9)
    end
    return values[i]
end
local function waterBiome(x,z)
    local i=x+16*z
    if biomeEpoch[i]~=fluidEpoch then
        biomeEpoch[i]=fluidEpoch
        local name=require("gen").biomeAt(biomeCX+x,biomeCZ+z)
        -- Vanilla 1.7.10 water multiplier is white except swamps.
        biomeValue[i]=(name=="swampland" or name=="swamp") and 1 or 0
    end
    return biomeValue[i]
end
-- Vanilla's signed 32-bit x multiply, then 64-bit mixing. As in the
-- baked world model, seed the offset with X and Z only: double plants'
-- halves and adjacent mesh sections see one coherent placement.
local function plantPosition(x,z)
    local gx,gz=biomeCX+x,biomeCZ+z
    local sx=(gx*3129871)&0xffffffff
    if sx>=0x80000000 then sx=sx-0x100000000 end
    local n=sx~(gz*116129781)
    n=n*n*42317861+n*11
    return x+(((n>>16)&15)/15-.5)*.5, z+(((n>>24)&15)/15-.5)*.5
end
local TALL_GRASS,ROSE,DANDELION=B.byName.tallgrass.id,B.byName.rose.id,B.byName.dandelion.id
local DOUBLE_GRASS=B.byName.double_grass.id
function M.build(cx, sy, cz)
    fluidEpoch=fluidEpoch+1
    biomeCX,biomeCZ=cx*16,cz*16
    gen=gen or require("gen")
    local modernPlants=gen.version==4
    local biomeTint=gen.version==3 or modernPlants
    if biomeTint then climate=climate or require("genbiomes").climate end
    fillWindow(cx, sy, cz)
    local solid, liquid, ice = batch(), batch(), batch()
    local P2 = PAD * PAD
    for y = 0, 15 do
        for z = 0, 15 do
            local rowBase = (z + 1) * PAD + (y + 1) * P2 + 1
            for x = 0, 15 do
                local v = win[rowBase + x + 1]
                local id = v & ID_MASK
                if id ~= 0 then
                    local kind = drawKind[id]
                    -- A regular cube with six opaque neighbors can emit no
                    -- faces. Skip the material/AO path for buried rock.
                    local wi=rowBase+x+1
                    if kind==1 and not B.byId[id].inset
                        and opaque[win[wi-1]&ID_MASK] and opaque[win[wi+1]&ID_MASK]
                        and opaque[win[wi-PAD]&ID_MASK] and opaque[win[wi+PAD]&ID_MASK]
                        and opaque[win[wi-P2]&ID_MASK] and opaque[win[wi+P2]&ID_MASK] then
                        goto nextBlock
                    end
                    if kind==4 then
                        local up,dn,e,w,s,n=win[wi+P2],win[wi-P2],win[wi+1],win[wi-1],win[wi+PAD],win[wi-PAD]
                        if up&ID_MASK~=id or dn&ID_MASK~=id or e&ID_MASK~=id or w&ID_MASK~=id or s&ID_MASK~=id or n&ID_MASK~=id then
                            FluidMesh.emit(liquid,waterRaw,waterCorner,x,y,z,waterBiome,v,up,dn,e,w,s,n)
                        end
                        goto nextBlock
                    end
                    local tiles = A.blockTiles[id]
                    if id==Snow.ID then
                        local wi=rowBase+x+1
                        emitBox(solid,x,y,z,Snow.box(v>>W.META_SHIFT),function() return tiles.side end,
                            function(side,border)
                                return flatLight(border and win[wi+FACES[DOOR_FACE[side]].dn] or v)
                            end,function(side,border)
                                if not border then return 0 end
                                local nv=win[wi+FACES[DOOR_FACE[side]].dn]
                                local nid=nv&ID_MASK
                                if opaque[nid] then return nil end
                                if nid==Snow.ID then
                                    local h=Snow.box(nv>>W.META_SHIFT)[5]
                                    if side==0 and h==1 or side==1 then return nil end
                                    if side>=2 then return h end
                                end
                                return 0
                            end)
                    elseif id==CACTUS then
                        emitCactus(solid,x,y,z,rowBase+x+1,tiles)
                    elseif kind == 3 then
                        local tint = biomeTint and tiles.biome and smoothTint(x,z,false)
                        local upper = id==DOUBLE_GRASS and ((v >> W.META_SHIFT) & 8)~=0
                        local face = upper and "top" or "side"
                        local tile = tint and tiles.biome[face] or tiles[face]
                        local modern = modernPlants and (id==TALL_GRASS or id==ROSE or id==DOUBLE_GRASS or id==DANDELION)
                        local px,pz=x,z
                        if modern then
                            px,pz=plantPosition(x,z)
                        end
                        emitCross(solid, px, y, pz, v, tile,id==REEDS,tint,modern)
                    elseif kind == 10 then
                        emitCrops(solid, x, y, z, v, tiles)
                    elseif kind == 11 then
                        -- Сундук — модель (TileEntityChestRenderer), не меш участка.
                    elseif kind == 5 then
                        emitTorch(solid, x, y, z, v, tiles.side)
                    elseif kind == 7 then
                        emitLadder(solid, x, y, z, v, tiles.side)
                    elseif kind == 8 then
                        local wi = rowBase + x + 1
                        emitTrapdoor(solid, x, y, z, (v >> W.META_SHIFT) & 15, tiles.side, function(side, border)
                            return doorLT(border and win[wi + FACES[DOOR_FACE[side]].dn] or v)
                        end)
                    elseif kind == 6 then
                        -- Дверь рисуется, только если на месте вторая половина.
                        local wi = rowBase + x + 1
                        local m = (v >> W.META_SHIFT) & 15
                        local otherV = win[wi + FACES[(m & 8) ~= 0 and 2 or 1].dn]
                        if (otherV & ID_MASK) == id then
                            local full = require("door").fullMetaOf(m, (otherV >> W.META_SHIFT) & 15)
                            emitDoor(solid, x, y, z, full, tiles, nil, function(side, border)
                                return doorLT(border and win[wi + FACES[DOOR_FACE[side]].dn] or v)
                            end)
                        end
                    elseif kind == 14 then
                        local wx,wy,wz=cx*16+x,sy*16+y,cz*16+z
                        local wi=rowBase+x+1
                        emitPane(solid,x,y,z,id,Pane.mask(wx,wy,wz),tiles,doorLT(v),wi)
                    elseif kind==15 or kind==16 then
                        local wi=rowBase+x+1
                        local wx,wy,wz=cx*16+x,sy*16+y,cz*16+z
                        local shape=Fence.layout(id,(v>>W.META_SHIFT)&15,wx,wy,wz)
                        emitFence(solid,x,y,z,shape,tiles.side,doorLT(v),wi)
                    elseif kind == 12 then
                        local wi=rowBase+x+1
                        local wx,wy,wz=cx*16+x,sy*16+y,cz*16+z
                        local shape=shapeFaces(shapeAt(v,wx,wy,wz))
                        local meta=(v >> W.META_SHIFT) & 15
                        local a,b,part=Shape.materials(id,meta)
                        local grainMeta=a and (meta>=2 and meta-2 or meta) or meta
                        local axis=B.logSlabAxis(a or id,grainMeta)
                        local otherAxis=b and B.logSlabAxis(b,grainMeta)
                        if a then tiles=A.blockTiles[a] end
                        local other=b and A.blockTiles[b]
                        for fi,f in ipairs(FACES) do
                            local dx,dy,dz=f.n[1],f.n[2],f.n[3]
                            local neighbor=shapeAt(win[wi+f.dn],wx+dx,wy+dy,wz+dz)
                            drawPatches(solid,x,y,z,shape[fi],fi,neighbor,wi,v,
                                M.shapeTile(tiles,f,fi,axis),other and M.shapeTile(other,f,fi,otherAxis),part,nil,axis,otherAxis)
                        end
                    elseif kind ~= 0 then
                        local b = id == Snow.ICE and ice or solid
                        local inset = B.byId[id].inset
                        -- Vanilla 1.7.10 uses unoccluded directional faces for
                        -- a light-emitting cube. Use its own light as a floor,
                        -- while all other cubes sample only their surroundings.
                        local own = id == LIT_ORE and B.emit[id] or nil
                        local wi = rowBase + x + 1
                        for fi = 1, 6 do
                            local f = FACES[fi]
                            local nid = win[wi + f.dn] & ID_MASK
                            local show
                            if nid == 0 then show = true
                            elseif opaque[nid] then show = false
                            else show = faceVisible(id, kind, nid) end
                            if id==Snow.ICE and drawKind[nid]==4 and fi<=2 then show=false end
                            if inset and fi > 2 then show = true end
                            -- Грядка: верх ниже края — виден всегда; бок к такой же
                            -- грядке (той же высоты) — не виден.
                            if kind == 9 then
                                if fi == 1 then show = true elseif fi > 2 and drawKind[nid] == 9 then show = false end
                            end
                            if show then
                                local sourceLight = own and flatLight(win[wi + f.dn], own)
                                local flip = not sourceLight and cornerLights(f, wi)
                                local corners = f.c
                                if id==Snow.ICE and fi>2 and drawKind[nid]==4 then
                                    -- Only the little ice lip above the adjoining water is exposed.
                                    local above=win[wi+f.dn+FACES[1].dn] & ID_MASK
                                    show=drawKind[above]~=4
                                    corners={}
                                    for k,p in ipairs(f.c) do
                                        corners[k]={p[1],math.max(p[2],waterCorner(x+p[1],y,z+p[3])),p[3]}
                                    end
                                elseif inset and fi > 2 then
                                    corners = {}
                                    for k = 1, 4 do
                                        local p = f.c[k]
                                        local q = {p[1], p[2], p[3]}
                                        for a = 1, 3 do
                                            if f.n[a] ~= 0 then q[a] = q[a] - f.n[a] * inset end
                                        end
                                        corners[k] = q
                                    end
                                end
                                if not show then goto nextFace end
                                local uvs = f.uv
                                if id==Snow.ICE and corners~=f.c then
                                    uvs={}
                                    for k,p in ipairs(corners) do local u,v=faceUV(fi,p);uvs[k]={u,v} end
                                end
                                if kind == 9 and fi ~= 2 then corners, uvs = lowered(fi, corners) end
                                local tileKey = f.tile
                                -- Лицо печи и тыквы — по метаданным, а не на одной
                                -- стороне (BlockFurnace/BlockPumpkin.getIcon).
                                local front = B.facing[id] and B.frontSide(id, (v >> W.META_SHIFT) & 15)
                                if front then
                                    if FACE_SIDE[fi] == front then tileKey = "front"
                                    elseif fi > 2 then tileKey = "side" end
                                end
                                local tile = tiles[tileKey]
                                local logAxis
                                if B.isLog[id] then
                                    local meta=(v>>W.META_SHIFT)&15
                                    logAxis=B.logAxis(meta)
                                    tile=B.logTile(tiles,meta,faceAxis[fi])
                                    uvs=logUV[logAxis] and logUV[logAxis][fi] or uvs
                                end
                                if tiles.snowed and fi>2 then
                                    local above=win[wi+FACES[1].dn]&ID_MASK
                                    if above==Snow.ID or above==28 then tile=tiles.snowed end
                                end
                                local tint, grassSide
                                if biomeTint and tiles.biome then
                                    local bt=tiles.biome
                                    if id==GRASS then
                                        if fi==1 and bt.top then tile,tint=bt.top,smoothTint(x,z,false)
                                        elseif fi>2 and tile~=tiles.snowed and bt.overlay then
                                            tile,tint,grassSide=bt.overlay,smoothTint(x,z,false),true
                                        end
                                    elseif B.isLeaves[id] and bt[tileKey] then
                                        tile=bt[tileKey]
                                        -- Vanilla birch and spruce leaf palettes are species-specific.
                                        tint=id==BIRCH_LEAVES and 0x80a755 or id==PINE_LEAVES and 0x619961 or smoothTint(x,z,true)
                                    end
                                end
                                if tiles.wet and kind == 9 and fi == 1 and ((v >> W.META_SHIFT) & 15) > 0 then tile = tiles.wet end
                                if drawKind[nid]==12 and not inset and (kind==1 or kind==2) then
                                    local dx,dy,dz=f.n[1],f.n[2],f.n[3]
                                    local nmask=shapeAt(win[wi+f.dn],cx*16+x+dx,sy*16+y+dy,cz*16+z+dz)
                                    drawPatches(b,x,y,z,shapeFaces(255)[fi],fi,nmask,wi,v,tile,nil,nil,own,logAxis,nil,tint,grassSide)
                                else
                                    local light, ao = LB, AOB
                                    if sourceLight then light, ao = sourceLight, nil end
                                    addQuad(b, x, y, z, corners, f.n, uvs, light, tile, flip, ao,tint,grassSide)
                                end
                                ::nextFace::
                            end
                        end
                    end
                end
                ::nextBlock::
            end
        end
    end
    return solid, liquid, ice
end

-- Один блок в начале координат с чужой плиткой (трещины —
-- RenderBlocks.renderBlockUsingTexture): та же форма, что в участке (Render
-- Bounds: крест у растений, плоскости у факела, сужение у кактуса), все шесть
-- граней куба (renderAllFaces). Возвращает пачку для mesh.arrays.
local ZERO_LT = {0, 0, 0, 0, 0, 0, 0, 0}
function M.single(id, meta, tile, wx, wy, wz)
    local b = batch()
    local kind = drawKind[id]
    local v = id | ((meta or 0) << W.META_SHIFT)
    if id==Snow.ID then
        emitBox(b,0,0,0,Snow.box(meta),function() return tile end,function() return ZERO_LT end)
    elseif id==CACTUS then
        emitCactus(b,0,0,0,nil,nil,tile)
    elseif kind == 3 then
        emitCross(b, 0, 0, 0, v, tile,id==REEDS)
    elseif kind == 10 then
        emitCrops(b, 0, 0, 0, v, {side = tile}, ZERO_LT)
    elseif kind == 5 then
        emitTorch(b, 0, 0, 0, v, tile)
    elseif kind == 7 then
        emitLadder(b, 0, 0, 0, v, tile, ZERO_LT)
    elseif kind == 8 then
        emitTrapdoor(b, 0, 0, 0, meta or 0, tile, function() return ZERO_LT end)
    elseif kind == 6 then
        local full = wx and require("door").fullMeta(wx, wy, wz) or (meta or 0)
        emitDoor(b, 0, 0, 0, full, nil, tile, function() return ZERO_LT end)
    elseif kind==14 then
        local mask=Pane.mask(wx,wy,wz)
        local nb
        if wx then
            nb={}
            for i,f in ipairs(FACES) do nb[i]=raw(wx+f.n[1],wy+f.n[2],wz+f.n[3]) or 0 end
        end
        emitPane(b,0,0,0,id,mask,A.blockTiles[id],ZERO_LT,nil,tile,nb)
    elseif kind==15 or kind==16 then
        emitFence(b,0,0,0,Fence.layout(id,meta,wx,wy,wz),tile,ZERO_LT,nil,true)
    elseif kind==12 then
        local faces=shapeFaces(shapeAt(v,wx,wy,wz))
        for fi=1,6 do drawPatches(b,0,0,0,faces[fi],fi,0,nil,nil,tile) end
    elseif kind ~= 0 and kind ~= 4 and kind ~= 11 then
        local inset = B.byId[id].inset
        for fi = 1, 6 do
            local f = FACES[fi]
            local corners = f.c
            if inset and fi > 2 then
                corners = {}
                for k = 1, 4 do
                    local p = f.c[k]
                    local q = {p[1], p[2], p[3]}
                    for a = 1, 3 do
                        if f.n[a] ~= 0 then q[a] = q[a] - f.n[a] * inset end
                    end
                    corners[k] = q
                end
            end
            local uvs = f.uv
            if kind == 9 and fi ~= 2 then corners, uvs = lowered(fi, corners) end
            addQuad(b, 0, 0, 0, corners, f.n, uvs, ZERO_LT, tile, false)
        end
    end
    return b
end

-- Грани с развёрткой — для всех, кто строит кубик блока вне мира (выпавший
-- блок, крошки): та же раскладка UV, что у граней участка.
M.FACES = FACES
M.faceUV = faceUV

return M
