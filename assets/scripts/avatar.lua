-- ---------------------------------------------------------------------------
-- avatar.lua — модель игрока (assets/models/player.gltf) и её движения.
--
-- В модели нет клипов анимации — только кости (голова, тело, руки, ноги).
-- Поза — формулы ModelBiped 1.7.10 (ходьба, покой, присед, взмах, предмет,
-- лук, защита мечом) по числам из anim.lua; предмет в руке — как
-- RenderPlayer.renderEquippedItems.
--
-- СКИНЫ. Скин — картинка 64×64 по развёртке модели (или старая 64×32 —
-- она переводится в 64×64, как ImageBufferDownload Minecraft 1.8: левые рука
-- и нога — зеркала правых). Встроенный — assets/skins/steve.png. Свои
-- скины игрок кладёт в пользовательскую папку игры «skins» (движок:
-- user_folder, рядом с собранной игрой; в Play-режиме — в папке данных
-- игры): новые файлы подхватываются на лету. K — следующий скин, выбор —
-- в настройках (Skin: …) и запоминается для всех миров.
-- ---------------------------------------------------------------------------
local Avatar = {}

local MODEL = "assets/models/player.gltf"
local obj
local Bind = require "avatarbind"
local worldParts, worldSkin = {}, nil
local WORLD_MAT = "assets/materials/avatar_world.sagemat"
local WORLD_SKIN = "sagecraft_avatar_world_skin"
local skins = {}
Avatar.skinIndex = 1
local phase, amount = 0, 0
local headYaw = 0

local Skin=require "avatarskin"

-- Добавить скин из файла path (key — как его помнить; title — подпись).
local function addSkin(path, key, title, stamp)
    local name = "skin:" .. key .. (stamp and (":" .. stamp) or "")
    local ok, tex = pcall(texture.load, path, name)
    if not ok or not tex or tex.width ~= 64 or (tex.height ~= 64 and tex.height ~= 32) then
        if ok and tex then log("Skin skipped (needs 64x64 or 64x32): " .. path) end
        return
    end
    local legacy=tex.height==32
    if legacy then
        name = name .. ":64"
        tex = Skin.normalize(tex, name)
    end
    tex.nearest = true
    tex.apply()
    skins[#skins + 1] = {path = path, key = key, name = name, title = title, pixels = tex, legacy = legacy}
end

local function hasUserFolder()
    return user_folder ~= nil and pcall(user_folder.path, "skins")
end

local function loadSkins()
    skins = {}
    local arg = LaunchArg("skin")
    if arg and arg ~= "" then addSkin(arg, arg, arg:match("([^/\\]+)$") or arg) end
    addSkin("assets/skins/steve.png", "assets/skins/steve.png", "Steve")
    if hasUserFolder() then
        for _, f in ipairs(user_folder.list("skins")) do
            -- Suppress only an identical leftover copy of the bundled Steve,
            -- not an edited/custom Steve. The old key falls back to the default.
            local bundledCopy = false
            if f.name:lower()=="steve.png" then
                local ok,same=pcall(function()
                    local a=texture.load("assets/skins/steve.png","sagecraft_steve_compare")
                    local b=texture.load(f.path,"sagecraft_user_steve_compare:"..math.floor(f.modified))
                    if not a or not b or a.width~=b.width or a.height~=b.height then return false end
                    for y=0,a.height-1 do for x=0,a.width-1 do
                        local p,q=a.get(x,y),b.get(x,y)
                        if p.x~=q.x or p.y~=q.y or p.z~=q.z or p.w~=q.w then return false end
                    end end
                    return true
                end)
                bundledCopy=ok and same
            end
            if not bundledCopy then
                addSkin(f.path, "user:" .. f.relative, f.name:gsub("%.[^.]+$", ""), math.floor(f.modified))
            end
        end
        user_folder.changed("skins")   -- отпечаток «как сейчас»: дальше — только новые правки
    end
    log("Skins: " .. #skins .. (hasUserFolder() and (" (own skins folder: " .. user_folder.path("skins") .. ")") or ""))
end

-- Выбрать скин по ключу (не нашёлся — первый).
local function selectKey(key)
    Avatar.skinIndex = 1
    for i, s in ipairs(skins) do if s.key == key then Avatar.skinIndex = i end end
end

Avatar.skins = function() return skins end

-- Список скинов без модели (настройки на титульном экране).
function Avatar.prepareSkins()
    if #skins == 0 then
        loadSkins()
        selectKey(require("menu").options.skin)
    end
end
function Avatar.skinTitle() local s = skins[Avatar.skinIndex]; return s and s.title or "-" end

-- Открыть папку своих скинов в проводнике.
function Avatar.openSkinsFolder()
    if hasUserFolder() then return user_folder.open("skins") end
    return false
end

-- Папка поменялась (положили, убрали, перезаписали файл) — перечитать,
-- оставив выбранный скин, если он ещё есть.
local checkTimer = 0
function Avatar.watchSkins(dt)
    checkTimer = checkTimer + dt
    if checkTimer < 1 or not hasUserFolder() then return end
    checkTimer = 0
    if not user_folder.changed("skins") then return end
    local key = skins[Avatar.skinIndex] and skins[Avatar.skinIndex].key
    loadSkins()
    selectKey(key)
    if Avatar._applied then Avatar.applySkin() end
    log("Skins reloaded: " .. #skins)
end

function Avatar.applySkin()
    local s = skins[Avatar.skinIndex]
    if not s or not obj then return end
    worldSkin = worldSkin or texture(WORLD_SKIN, 64, 64)
    worldSkin.nearest = true
    for y = 0, 63 do for x = 0, 63 do
        worldSkin.set(x, y, s.pixels.get(x,y))
    end end
    worldSkin.apply()
    for _, part in pairs(worldParts) do SetMaterial(part, WORLD_MAT) end

    -- Only the hand and inventory preview have independent lighting.
    local mat = "sagecraft_skin_" .. Avatar.skinIndex
    material(mat, {texture = s.name, nearest = true, cutoff = 0.05, double_sided = true, unlit = true})
    Avatar.material = mat
    require("hand").setMaterial(mat,s.legacy)
    material("sagecraft_skin_preview", {texture = s.name, nearest = true, cutoff = 0.05, double_sided = true, unlit = true})
    if Avatar.previewObj then SetMaterial(Avatar.previewObj, "sagecraft_skin_preview") end
    Avatar.skinPath = s.key
    Avatar._lr = nil            -- новый материал — свет заново
    Avatar._applied = true
end
local applySkin = Avatar.applySkin

-- Персонаж в рюкзаке (GuiInventory.func_147046_a 1.7.10): копия модели
-- вдали от мира снимается ОРТОГРАФИЧЕСКОЙ камерой в текстуру, как интерфейс
-- оригинала рисует существо: 30 пикселей интерфейса на блок, ноги — в точке
-- (51, 75) окна. Кадр — прямоугольник окна PREVIEW_RECT; текстура — по
-- пикселю экрана на пиксель (масштаб окна U.WIN), без растяжения.
-- Keep the UI studio outside the 500-block sky mesh and the playable world.
-- The render texture draws scene meshes as well as the studio model.
local PREVIEW_DISTANCE = 2048
local PREVIEW_GUARD = 1024
local previewY = -PREVIEW_DISTANCE
local PREVIEW_SCALE = 30
Avatar.PREVIEW_RECT = {21, 5, 60, 80}          -- x, y, ширина, высота в пикселях окна
Avatar.PREVIEW_FEET = {51, 75}
Avatar.previewTexture = "sagecraft_preview"
local previewCam
local previewFactor
local previewCenterOffset
local function pixelsPerUnit()
    local viewportScale = GetUIPixelScale and GetUIPixelScale() or 2
    return math.max(1, math.floor(require("ui").WIN * viewportScale + 0.5))
end

local function syncPreviewResolution()
    local factor = pixelsPerUnit()
    if factor == previewFactor then return end
    previewFactor = factor
    local r = Avatar.PREVIEW_RECT
    AddRenderTexture(previewCam, {width = r[3] * factor, height = r[4] * factor})
end
local previewJoints = {}
local previewPivots, previewItems = {}, {}

local function initPreview()
    local o = SpawnObject("Preview Model")
    o.Transform.Position = Vec3(0, previewY, 0)
    AddAnimatedModel(o, MODEL)
    Avatar.previewObj = o
    previewCam = SpawnObject("Preview Camera")
    local r, f = Avatar.PREVIEW_RECT, Avatar.PREVIEW_FEET
    -- Центр кадра над ногами: (центр − ноги) пикселей окна / 30 блоков.
    previewCenterOffset = (f[2] - (r[2] + r[4] / 2)) / PREVIEW_SCALE
    -- Модель смотрит на −Z: камера стоит перед ней.
    previewCam.Transform.Position = Vec3(0, previewY + previewCenterOffset, -10)
    previewFactor = pixelsPerUnit()
    AddRenderTexture(previewCam, {name = Avatar.previewTexture,
                                  width = r[3] * previewFactor, height = r[4] * previewFactor,
                                  ortho = true, size = r[4] / 2 / PREVIEW_SCALE, near = 0.1, far = 30,
                                  look = Vec3(0, previewY + previewCenterOffset, 0),
                                  -- RenderHelper.enableStandardItemLighting: свет спереди-сверху.
                                  studio = true, ambient = 0.6, lightIntensity = 1.4, lightDir = Vec3(-0.3, -0.5, 1),
                                  continuous = false, clear = Vec4(0, 0, 0, 0)})
end

function Avatar.setPreview(on)
    Avatar.previewOn = on
    if previewCam then
        if on then syncPreviewResolution() end
        AddRenderTexture(previewCam, {update = on and "continuous" or "demand"})
    end
end

-- The stock model is rigid per limb. Keep its exact boxes, UVs and
-- pivots, but use the same world-mesh renderer as mobs for voxel lighting.
local function makeWorldPart(name, geometry)
    local p, n, uv, ix = {}, {}, {}, {}
    for i = 2, #geometry do
        local q = geometry[i]
        local k = #p // 3
        for v=0,3 do
            for axis=1,3 do
                p[#p+1] = q[3 + v*3 + axis]
                n[#n+1] = q[axis]
            end
            uv[#uv+1] = q[16 + 2*(v%2)]
            uv[#uv+1] = 1 - q[17 + 2*(v//2)]
        end
        for _, j in ipairs({1,3,2,3,4,2}) do ix[#ix+1] = k+j end
    end
    local part = SpawnObject("Player " .. name)
    part:SetParent(obj)
    local m = mesh()
    m.arrays{position=p,normal=n,uv=uv,index=ix}
    m.apply(part)
    local r = part:GetRenderer()
    if r then r.CastShadows = false; r.Layer = "avatar_hidden" end
    return part
end

function Avatar.init(playerObj)
    obj = SpawnObject("Player Model")
    obj:SetParent(playerObj)
    obj.Transform.Position = Vec3(0, 0, 0)
    -- Лицо модели — на −Z (грань с лицом в развёртке), туда же смотрит
    -- игрок и камера движка: поворачивать не нужно.
    obj.Transform.Rotation = Vec3(0, 0, 0)
    for name, geometry in pairs(Bind) do worldParts[name] = makeWorldPart(name, geometry) end
    initPreview()
    loadSkins()
    -- Выбор — общий для всех миров (настройки), у старых сохранений — свой.
    local Save = require "save"
    local arg = LaunchArg("skin")
    local want = (arg ~= nil and arg ~= "") and arg or require("menu").options.skin or (Save.data and Save.data.skin)
    selectKey(want)
    applySkin()
end

function Avatar.nextSkin()
    if #skins == 0 then loadSkins() end
    if #skins == 0 then return end
    Avatar.skinIndex = Avatar.skinIndex % #skins + 1
    require("menu").options.skin = skins[Avatar.skinIndex].key
    applySkin()
    log("Skin: " .. skins[Avatar.skinIndex].key)
end

-- --- Поза ModelBiped 1.7.10 -------------------------------------------------
--
-- Углы считаются в модели Minecraft (Y вниз, лицо к −Z, правая рука на
-- x = −5 пикселей, радианы) — формулы ModelBiped.setRotationAngles слово в
-- слово. Модель игры — Y вверх, правая рука на +X: переход — поворот на 180°
-- вокруг Z (D = diag(−1, −1, 1)). Поворот кости в модели игры = D·R·D⁻¹, то
-- есть углы X и Y меняют знак; сдвиг точки вращения — (−dx, −dy, dz)/16.
-- Порядок поворотов ModelRenderer — Z, затем Y, затем X; движок ставит свои
-- углы (Ry·Rx·Rz), поэтому поворот переводится через матрицу (mat.lua).
local M = require "mat"
local Anim = require "anim"
local B = require "blocks"
local Held = require "avatarheld"
local PI = math.pi
local sin, cos, sqrt = math.sin, math.cos, math.sqrt

-- ModelBiped angles are shared with the inventory preview.
local JOINTS = {"Head", "Body", "Right Arm", "Left Arm", "Right Leg", "Left Leg", "Waist"}
local function posePart(name, x, y, z, dx, dy, dz)
    local part, bind = worldParts[name], Bind[name][1]
    local ex, ey, ez = M.eulerOf(M.modelRotation(-x, -y, z))
    part.Transform.Position = Vec3(bind[1] - (dx or 0)/16, bind[2] - (dy or 0)/16, bind[3] + (dz or 0)/16)
    part.Transform.Rotation = Vec3(ex, ey, ez)
end

-- Как держит предмет: 0 — ничего, 1 — предмет, 3 — защита (heldItemRight).
-- aim — лук натянут (aimedBow).
local function bipedAngles(limb, amount, age, headYaw, headPitch, sw, sneak, held, aim, heldLeft, swLeft)
    heldLeft,swLeft=heldLeft or 0,swLeft or 0
    if aim==true then aim="main" end
    local a = {}
    a.headY, a.headX = math.rad(headYaw), math.rad(headPitch)
    a.rArmX = cos(limb * 0.6662 + PI) * 2 * amount * 0.5
    a.lArmX = cos(limb * 0.6662) * 2 * amount * 0.5
    a.rArmZ, a.lArmZ = 0, 0
    a.rLegX = cos(limb * 0.6662) * 1.4 * amount
    a.lLegX = cos(limb * 0.6662 + PI) * 1.4 * amount
    if held ~= 0 then a.rArmX=a.rArmX*.5-PI/10*held end
    if heldLeft ~= 0 then a.lArmX=a.lArmX*.5-PI/10*heldLeft end
    a.rArmY,a.lArmY=held==3 and -PI/6 or 0,heldLeft==3 and PI/6 or 0
    -- Body yaw follows the swinging side; arms can still finish their own
    -- six-tick swings independently when two inputs occur close together.
    a.bodyY=sin(sqrt(math.max(sw,swLeft))*PI*2)*.2*(swLeft>sw and -1 or 1)
    a.rArmPX, a.rArmPZ = -cos(a.bodyY) * 5, sin(a.bodyY) * 5
    a.lArmPX, a.lArmPZ = cos(a.bodyY) * 5, -sin(a.bodyY) * 5
    a.rArmY = a.rArmY + a.bodyY
    a.lArmY = a.lArmY + a.bodyY
    a.lArmX = a.lArmX + a.bodyY
    local function swing(prefix,progress)
        if progress<=0 then return end
        local angle=1-(1-progress)^4
        local lift=sin(angle*PI)*1.2-sin(progress*PI)*(a.headX-.7)*.75
        a[prefix.."X"]=a[prefix.."X"]-lift
        a[prefix.."Y"]=a[prefix.."Y"]+a.bodyY*2
        a[prefix.."Z"]=-.4*sin(progress*PI)
    end
    swing("rArm",sw);swing("lArm",swLeft)
    -- Присед: тело на 0.5 рад вперёд, руки +0.4, ноги назад и вверх, голова
    -- ниже на пиксель (sneak — доля перехода 0..1).
    a.bodyX = 0.5 * sneak
    a.rArmX = a.rArmX + 0.4 * sneak
    a.lArmX = a.lArmX + 0.4 * sneak
    a.legPZ = 0.1 + 3.9 * sneak
    a.legPY = 12 - 3 * sneak
    a.headPY = 1 * sneak
    -- Покачивание рук на месте.
    a.rArmZ = a.rArmZ + cos(age * 0.09) * 0.05 + 0.05
    a.lArmZ = a.lArmZ - cos(age * 0.09) * 0.05 - 0.05
    a.rArmX = a.rArmX + sin(age * 0.067) * 0.05
    a.lArmX = a.lArmX - sin(age * 0.067) * 0.05
    if aim then
        a.rArmZ, a.lArmZ = 0, 0
        a.rArmY = a.headY - .1 - (aim=="off" and .4 or 0)
        a.lArmY = a.headY + .1 + (aim=="main" and .4 or 0)
        a.rArmX = -PI / 2 + a.headX
        a.lArmX = -PI / 2 + a.headX
        a.rArmZ = a.rArmZ + cos(age * 0.09) * 0.05 + 0.05
        a.lArmZ = a.lArmZ - cos(age * 0.09) * 0.05 - 0.05
        a.rArmX = a.rArmX + sin(age * 0.067) * 0.05
        a.lArmX = a.lArmX - sin(age * 0.067) * 0.05
    end
    return a
end
Avatar.bipedAngles = bipedAngles

-- World items live under their respective limb. The inventory avatar uses
-- skinned joint offsets; its attachment pivots reproduce those same local
-- bind transforms, not screen coordinates or the other hand's matrix.
local sides={"main","off"}
local armName={main="Right Arm",off="Left Arm"}
local worldItems={}
local hideScale=Vec3(.0001,.0001,.0001)
local function itemState(items,side,parent,tag)
    if items[side] then return items[side] end
    local o=SpawnObject(tag.." "..armName[side].." Item")
    o:SetParent(parent)
    o.Transform.Scale=hideScale
    local state={obj=o}
    items[side]=state
    return state
end
local function hideItem(state)
    if not state or not state.visible then return end
    state.obj:GetRenderer().Layer="avatar_hidden"
    state.obj.Transform.Scale=hideScale
    state.visible=false
end
local function activeUse(side,id)
    local u=side=="off" and Anim.offUse or side=="main" and Anim.use or nil
    if u and u.id==id then return u end
end
local function setHeld(state,id,side,sneak,u,inPreview)
    if id==0 then hideItem(state); return end
    local Hand=require "hand"
    local want=id
    if u and u.action=="bow" and B.byId[id].bow then
        local j=u.max-u.count
        want=j>=18 and B.byName.bow_pulling_2.id or j>=13 and B.byName.bow_pulling_1.id
            or j>0 and B.byName.bow_pulling_0.id or id
    end
    local key=Hand.meshKey(want)
    if state.key~=key then
        Hand.setItemMesh(state.obj,want)
        state.key=key
        state.obj:GetRenderer().CastShadows=false
    end
    state.obj:GetRenderer().Layer="default"
    state.visible=true
    M.applyTo(state.obj,Held.matrix(id,side,sneak))
    local sky,block=Avatar._sky or 15,Avatar._block or 0
    if inPreview then sky,block=15,0 end
    require("lightmap").applyLevels(state.obj,sky,block)
end
local function poseFlags(held,u)
    return held==0 and 0 or u and u.action=="block" and 3 or 1
end
local function bowHand(main,off)
    return main and main.action=="bow" and "main" or off and off.action=="bow" and "off" or nil
end
local function poseHeld(limb,strength,yaw,pitch,main,off,mu,ou)
    local _,_,leftSwing=Anim.offPose()
    return bipedAngles(limb,strength,Anim.age(),yaw,pitch,Anim.swingProgress(),Anim.sneak,
        poseFlags(main,mu),bowHand(mu,ou),poseFlags(off,ou),leftSwing)
end

-- World objects use the shader lightmap; the first-person hand keeps
-- its camera-local material (no world fog or red hurt tint).
function Avatar.light(P, red)
    if not Avatar.material then return end
    local Light = require "lightmap"
    local x, y, z = P.viewPosition()
    local s, b = Light.levels(x, y + P.HEIGHT * 0.66, z)
    if red ~= Avatar._hurt then
        Avatar._hurt = red
        SetMaterialParam(WORLD_MAT, "uTint", red and Vec3(1,.3185,.3185) or Vec3(1,1,1))
    end
    if s ~= Avatar._sky or b ~= Avatar._block then
        Avatar._sky, Avatar._block = s, b
        for _, part in pairs(worldParts) do Light.applyLevels(part, s, b) end
    end
    local r, g, bl = Light.at(s, b)
    if r ~= Avatar._lr or g ~= Avatar._lg or bl ~= Avatar._lb then
        Avatar._lr, Avatar._lg, Avatar._lb = r, g, bl
        -- Same RGBA8 lightmap transfer as the world textures (sRGB to linear).
        local function lin(c) return c <= .04045 and c / 12.92 or ((c+.055)/1.055)^2.4 end
        material.Set(Avatar.material, "albedo", Vec3(lin(r), lin(g), lin(bl)))
    end
end

-- visible — вид от третьего лица; heldId — что в руке.
function Avatar.update(dt, P, visible, heldId, offId)
    if not obj then return end
    Avatar.watchSkins(dt)
    Avatar.light(P, visible and require("hurt").red() or false)
    if visible ~= Avatar._worldVisible then
        Avatar._worldVisible = visible
        for _, part in pairs(worldParts) do
            part:GetRenderer().Layer = visible and "default" or "avatar_hidden"
        end
    end
    obj.Transform.Scale = visible and Vec3(1, 1, 1) or Vec3(0.0001, 0.0001, 0.0001)
    -- Тень игрока (RenderPlayer: shadowSize 0.5) — только когда модель видна.
    local Sh = require "shadows"
    Avatar.shadow = Avatar.shadow or Sh.new("Player Shadow")
    if not visible then
        for _,state in pairs(worldItems) do hideItem(state) end
        Sh.hide(Avatar.shadow)
        return
    end
    local sx, sy, sz = P.viewPosition()
    Sh.place(Avatar.shadow, sx, sy, sz, 0.5, 1, Sh.camera())

    -- Тело повёрнуто по renderYawOffset; голова — на разность со взглядом.
    -- Рыскание Minecraft идёт в обратную сторону, наклон вниз — плюс.
    local body = Anim.bodyYaw()
    obj.Transform.Rotation = Vec3(0, body - Anim.viewYaw(), 0)
    local limb, amount = Anim.limbs()
    local held,off=heldId or 0,offId or 0
    local mainUse,offUse=activeUse("main",held),activeUse("off",off)
    local a=poseHeld(limb,amount,-(Anim.viewYaw()-body),-P.pitch,held,off,mainUse,offUse)

    posePart("Head", a.headX, a.headY, 0, 0, a.headPY, 0)
    posePart("Body", a.bodyX, a.bodyY, 0)
    posePart("Right Arm", a.rArmX, a.rArmY, a.rArmZ, a.rArmPX + 5, 0, a.rArmPZ)
    posePart("Left Arm", a.lArmX, a.lArmY, a.lArmZ, a.lArmPX - 5, 0, a.lArmPZ)
    posePart("Right Leg", a.rLegX, 0, 0, 0, a.legPY - 12, a.legPZ)
    posePart("Left Leg", a.lLegX, 0, 0, 0, a.legPY - 12, a.legPZ)
    -- Присед поднимает ноги на 3 пикселя модели (rotationPointY 12 -> 9), и
    -- без сдвига всей модели вниз ступни висели над землёй — «игрок в
    -- воздухе». Модель опускается ровно на подъём ног: ступни на блоке.
    obj.Transform.Position = Vec3(0, -(12 - a.legPY) / 16, 0)

    for _,side in ipairs(sides) do
        local id,u=side=="main" and held or off,side=="main" and mainUse or offUse
        if side=="main" then u=mainUse end
        if id~=0 or worldItems[side] then
            setHeld(itemState(worldItems,side,worldParts[armName[side]],"Player"),id,side,Anim.sneak,u,false)
        end
    end
end

-- Каждый кадр, пока открыт рюкзак: углы от курсора (func_147046_a) —
--   mx = (guiLeft + 51) − мышь X, my = (guiTop + 75 − 50) − мышь Y;
--   вся модель наклоняется на −atan(my/40)·20° (вокруг ног),
--   тело — atan(mx/40)·20°, взгляд — atan(mx/40)·40° (голова — разность),
--   наклон взгляда — −atan(my/40)·20°.
-- Остальная поза (руки, ноги, взмах, предмет, присед) — та же, что у модели
-- в мире: ModelBiped по числам anim.lua. Настоящий игрок не трогается —
-- у превью своя копия модели.
function Avatar.updatePreview(P, heldId, offId)
    if not Avatar.previewOn or not Avatar.previewObj or not P then return end
    syncPreviewResolution()
    -- A flying player can approach the lower studio. Switch both the camera
    -- and the model to the opposite side before the world sky can enter its frustum.
    local nextY = math.abs(P.pos.y + PREVIEW_DISTANCE) < PREVIEW_GUARD
        and PREVIEW_DISTANCE or -PREVIEW_DISTANCE
    if nextY ~= previewY then
        previewY = nextY
        local y = previewY + previewCenterOffset
        previewCam.Transform.Position = Vec3(0, y, -10)
        AddRenderTexture(previewCam, {look = Vec3(0, y, 0)})
    end
    local o = Avatar.previewObj
    local S = require("ui").WIN
    local c, size = ui.cursor(), ui.size()
    local guiLeft, guiTop = size.x / 2 - 88 * S, size.y / 2 - 83 * S
    local mouseX, mouseY = (c.x - guiLeft) / S, (c.y - guiTop) / S
    local mx = Avatar.PREVIEW_FEET[1] - mouseX
    local my = Avatar.PREVIEW_FEET[2] - 50 - mouseY
    local tilt = -math.atan(my / 40) * 20
    local bodyYaw = math.atan(mx / 40) * 20
    local viewYaw = math.atan(mx / 40) * 40
    local pitch = -math.atan(my / 40) * 20
    -- Вся модель: наклон вокруг ног (снаружи), затем поворот тела. Знаки —
    -- в осях движка: модель смотрит на −Z, к камере; мышь левее — поворот
    -- к левому краю экрана (+X), мышь выше — верх модели уходит от камеры.
    local m = M.identity()
    M.translate(m, 0, previewY, 0)
    M.rotate(m, -tilt, 1, 0, 0)
    M.rotate(m, -bodyYaw, 0, 1, 0)
    -- RenderPlayer.preRenderCallback: игрок рисуется в 0.9375 своего размера.
    M.scale(m, 0.9375, 0.9375, 0.9375)
    for _, name in ipairs(JOINTS) do
        if (previewJoints[name] or -1) < 0 then previewJoints[name] = JointIndex(o, name) end
    end
    local held,off=heldId or 0,offId or 0
    local mainUse,offUse=activeUse("main",held),activeUse("off",off)
    local limb,amount=Anim.limbs()
    local a=poseHeld(limb,amount,viewYaw-bodyYaw,pitch,held,off,mainUse,offUse)
    local function poseP(name, x, y, z)
        local j = previewJoints[name]
        if not j or j < 0 then return end
        local ex, ey, ez = M.eulerOf(M.modelRotation(-x, -y, z))
        SetJointRotation(o, j, ex, ey, ez)
    end
    local function shiftP(name, dx, dy, dz)
        local j = previewJoints[name]
        if j and j >= 0 then SetJointOffset(o, j, -dx / 16, -dy / 16, dz / 16) end
    end
    poseP("Head", a.headX, a.headY, 0)
    shiftP("Head", 0, a.headPY, 0)
    poseP("Body", a.bodyX, a.bodyY, 0)
    poseP("Right Arm", a.rArmX, a.rArmY, a.rArmZ)
    poseP("Left Arm", a.lArmX, a.lArmY, a.lArmZ)
    shiftP("Right Arm", a.rArmPX + 5, 0, a.rArmPZ)
    shiftP("Left Arm", a.lArmPX - 5, 0, a.lArmPZ)
    poseP("Right Leg", a.rLegX, 0, 0)
    poseP("Left Leg", a.lLegX, 0, 0)
    shiftP("Right Leg", 0, a.legPY - 12, a.legPZ)
    shiftP("Left Leg", 0, a.legPY - 12, a.legPZ)
    M.translate(m, 0, -(12 - a.legPY) / 16, 0)
    M.applyTo(o, m)
    for _,side in ipairs(sides) do
        local id,u=side=="main" and held or off,offUse
        if side=="main" then u=mainUse end
        local name=armName[side]
        if (id~=0 or previewItems[side]) and (previewJoints[name] or -1)>=0 then
            local pivot=previewPivots[side]
            if not pivot then
                pivot=SpawnObject("Inventory "..name.." Pivot")
                pivot:SetParent(o)
                previewPivots[side]=pivot
            end
            local r=side=="main"
            local bind=Bind[name][1]
            local ex,ey,ez=M.eulerOf(M.modelRotation(r and -a.rArmX or -a.lArmX,
                r and -a.rArmY or -a.lArmY,r and a.rArmZ or a.lArmZ))
            local dx=r and a.rArmPX+5 or a.lArmPX-5
            pivot.Transform.Position=Vec3(bind[1]-dx/16,bind[2],bind[3]+(r and a.rArmPZ or a.lArmPZ)/16)
            pivot.Transform.Rotation=Vec3(ex,ey,ez)
            setHeld(itemState(previewItems,side,pivot,"Inventory"),id,side,Anim.sneak,u,true)
        end
    end
end

function Avatar.checkHeld(P)
    local ids={B.byName.stone.id,B.byName.iron_pickaxe.id,B.byName.apple.id}
    local beforePreview=Avatar.previewOn
    local near=function(a,b) return math.abs(a-b)<1e-5 end
    local function localGrip(side,amount)
        local m=Held.anchor(side,amount)
        local x,y,z=M.apply(m,0,0,0)
        assert(near(x,side=="off" and -.0625 or .0625) and near(y,-.625-.2*amount)
            and near(z,-.125),"grip axes and order")
    end
    for _,side in ipairs(sides) do
        localGrip(side,0);localGrip(side,1)
        for i,id in ipairs(ids) do
            local m=Held.matrix(id,side,0)
            local _,_,_,_,_,_,sx,sy,sz=M.decompose(m)
            assert(sx>0 and near(sx,sy) and near(sy,sz),"finite positive uniform scale")
            assert(near(sx,({.375,.85,.55})[i]),"display transform scale")
        end
    end
    local base=bipedAngles(0,0,0,0,0,0,0,0,false,0,0)
    local dual=bipedAngles(0,0,0,0,0,0,0,1,false,1,0)
    assert(near(dual.lArmX-base.lArmX,-PI/10) and near(dual.rArmX-base.rArmX,-PI/10),"dual hold pose")
    local walk=bipedAngles(0,.5,0,0,0,0,0,1,false,1,0)
    local sprint=bipedAngles(0,1,0,0,0,0,0,1,false,1,0)
    assert(sprint.rArmX<walk.rArmX and sprint.lArmX>walk.lArmX,"walking and sprinting")
    local crouch=bipedAngles(0,0,0,0,0,0,1,1,false,1,0)
    assert(near(crouch.lArmX-dual.lArmX,.4) and near(crouch.rArmX-dual.rArmX,.4),"crouch pose")
    local hit=bipedAngles(0,0,0,0,0,.21,0,1,false,1,0)
    local offHit=bipedAngles(0,0,0,0,0,0,0,1,false,1,.21)
    assert(hit.rArmX<dual.rArmX and near(hit.rArmZ-dual.rArmZ,offHit.lArmZ-dual.lArmZ)
        and near(hit.bodyY,-offHit.bodyY),"side-specific swing")
    local aimL=bipedAngles(0,0,0,0,0,0,0,1,"off",1,0)
    local aimR=bipedAngles(0,0,0,0,0,0,0,1,"main",1,0)
    assert(near(aimL.lArmX,-PI/2) and near(aimL.lArmY,-aimR.rArmY)
        and near(aimL.rArmY,-aimR.lArmY),"left and right bow")
    for _,pair in ipairs({{ids[1],0},{0,ids[1]},{ids[2],0},{0,ids[2]},
                           {ids[3],0},{0,ids[3]},{ids[1],ids[2]},{ids[3],ids[2]},{0,0}}) do
        Avatar.update(0,P,true,pair[1],pair[2])
        Avatar.setPreview(true)
        Avatar.updatePreview(P,pair[1],pair[2])
        for _,states in ipairs({worldItems,previewItems}) do
            for idx,side in ipairs(sides) do
                assert((states[side] and states[side].visible or false)==(pair[idx]~=0),"draw only occupied hand")
                if pair[idx]~=0 then assert(states[side].key==require("hand").meshKey(pair[idx]),"wrong mesh on hand") end
            end
        end
    end
    Avatar.update(0,P,false,0,0)
    Avatar.setPreview(beforePreview==true)
    return "AVATARHELDCHECK: PASS 9 combinations in world and preview, transforms, walk, sprint, crouch, swing, bow"
end

return Avatar
