local W, B = require "world", require "blocks"
local Calendar, Layer = require "seasoncalendar", require "snowblock"
local Weather=require "weather"
local Precip = require "precipitation"
local T = {}
local Light = require "light"
T.MELT_DELAY=3
T.HEAT_RADIUS=2
local heat,queued,head,tail,heatClock={},{},1,0,0
local TORCH,FURNACE=B.byName.torch.id,B.byName.lit_furnace.id
local offsets={}
for y=-T.HEAT_RADIUS,T.HEAT_RADIUS do for z=-T.HEAT_RADIUS,T.HEAT_RADIUS do for x=-T.HEAT_RADIUS,T.HEAT_RADIUS do
    local d=math.abs(x)+math.abs(y)+math.abs(z)
    if d>0 and d<=T.HEAT_RADIUS then offsets[#offsets+1]={x,y,z} end
end end end
function Light.onWarmIce(key)
    if queued[key] then return end
    tail=tail+1
    queued[key],heat[tail]=true,{key,heatClock+T.MELT_DELAY}
end
local SNOW, ICE, WATER, MARK = Layer.ID, Layer.ICE, Layer.WATER, Layer.NATURAL
local DIR={{1,0},{0,1},{-1,0},{0,-1}}
local acc, cursor, near, pulse, rng = 0, 0, 0, 0, 314159
local snowDue=0
local SHORE_R, SHORE_W = 12, 25
local R, WIDTH = 32, 65
local AREA=WIDTH*WIDTH

local function random()
    rng=(rng*1664525+1013904223)&0xffffffff
    return rng/4294967296
end

function T.reset()
    acc,cursor,near,pulse,snowDue=0,0,0,0,0
    heat,queued,head,tail,heatClock={},{},1,0,0
end

function T.warm(x,y,z)
    if W.blockLight(x,y,z)<Light.iceMeltLevel then return false end
    for _,d in ipairs(offsets) do
        local id=W.get(x+d[1],y+d[2],z+d[3])
        if id==TORCH or id==FURNACE then return true end
    end
    return false
end

function T.processHeat(change,dt)
    heatClock=heatClock+(dt or 0)
    -- Light propagation queues only ice which receives heat. Recheck before
    -- changing the block so a removed torch or a cold furnace cannot melt it.
    for _=1,16 do
        local job=heat[head]
        if not job or job[2]>heatClock then return false end
        local key=job[1]
        heat[head],queued[key]=nil,nil
        head=head+1
        if head>tail then head,tail=1,0 end
        local x,y,z=Light.unpackXYZ(key)
        if W.get(x,y,z)==ICE and T.warm(x,y,z) and change(x,y,z,WATER,0) then return true end
    end
    return false
end

local function coast(x,y,z)
    for _,d in ipairs(DIR) do
        local nx,nz=x+d[1],z+d[2]
        local c=W.chunk(nx//16,nz//16)
        if c and c.generated then
            local id=W.get(nx,y,nz)
            if id==ICE or B.opaque[id] and B.solid[id] then return true end
        end
    end
    return false
end

function T.meltColumn(c,x,z,winter,change,keepSnow)
    local byColumn = c.seasonal
    local cells=byColumn and byColumn[(x&15)+16*(z&15)]
    if not cells then return false end
    for y in pairs(cells) do
        local id,meta=W.get(x,y,z),W.meta(x,y,z)
        if Layer.isNatural(id,meta) and
            (not winter and (id==ICE or not keepSnow) or id==SNOW and (W.blockLight(x,y,z)>11 or not Layer.supported(x,y,z))) then
            if id==ICE then
                return change(x,y,z,WATER,0)
            end
            local level=meta&7
            if level==7 and W.get(x,y+1,z)==SNOW and not Layer.isNatural(SNOW,W.meta(x,y+1,z)) then
                return change(x,y,z,SNOW,7)
            end
            if level==0 or not Layer.supported(x,y,z) then return change(x,y,z,0,0) end
            return change(x,y,z,SNOW,MARK|(level-1))
        end
    end
    return false
end

function T.accumulate(x,z,strength,change,player,waterOnly,noFreeze)
    local c=W.chunk(x//16,z//16)
    if not c or not c.lit or not c.built then return false end
    local top=Precip.column(x,z)
    if not top then return false end
    local y=top.blockY
    local id=W.get(x,y,z)
    if id==WATER then
        if noFreeze or W.meta(x,y,z)~=0 then return false end
        if y+1>=W.HEIGHT or W.get(x,y+1,z)~=0 or W.sky(x,y+1,z)<15 or T.warm(x,y,z)
            or not coast(x,y,z) then return false end
        if player and math.abs(player.pos.x-(x+.5)) < .8 and math.abs(player.pos.z-(z+.5)) < .8
            and player.pos.y<y+1 and player.pos.y+1.8>y then return false end
        return change(x,y,z,ICE,MARK)
    end
    if waterOnly or strength<=0 then return false end
    local level=0
    if id==SNOW then
        local m=W.meta(x,y,z)
        if not Layer.isNatural(id,m) or m&7==7 then return false end
        if random()>strength*.65 then return false end
        level=(m&7)+1
    else
        y=y+1
        -- No plant or placed block is overwritten by the calendar.
        if W.get(x,y,z)~=0 then return false end
    end
    if not Layer.supported(x,y,z) or W.sky(x,y+1,z)<15 or W.blockLight(x,y,z)>11 then return false end
    if player and not player.canPlace(x,y,z,SNOW,level) then return false end
    return change(x,y,z,SNOW,MARK|level)
end

local function changeSeason(x,y,z,id,meta)
    return require("interact").setBlock(x,y,z,id,meta,true)
end

function T.update(dt,player,strength)
    heatClock=heatClock+dt
    snowDue=math.max(0,snowDue-dt)
    acc=math.min(.25,acc+dt)
    if acc<.125 then return end
    acc=acc-.125
    local winter=Calendar.winter()
    local manual=Weather.getSnowMode() == "on"
    local x0,z0=math.floor(player.pos.x),math.floor(player.pos.z)
    local change=changeSeason
    if T.processHeat(change) then return end
    -- Give nearby water its own turn, even with no snowfall. Move around
    -- a 25x25 patch without repeated rolls; cap all work to one edit/frame.
    pulse=1-pulse
    if winter and pulse==1 then
        for _=1,36 do
            near=(near+89)%(SHORE_W*SHORE_W)
            local x,z=x0+(near%SHORE_W)-SHORE_R,z0+(near//SHORE_W)-SHORE_R
            local c=W.chunk(x//16,z//16)
            if c and c.lit and c.built then
                local roof=Precip.column(x,z)
                if roof and W.get(x,roof.blockY,z)==WATER and Precip.biome(x,z)~="desert"
                    and T.accumulate(x,z,0,change,player,true) then return end
            end
        end
    end
    -- At most three new snow/drift edits per second, independent of
    -- particle density. Leave shoreline freezing on its own schedule.
    if snowDue>0 then return end
    snowDue=.34
    -- Keep the wider accumulation and thaw pass for all nearby chunks.
    for _=1,24 do
        cursor=(cursor+167)%AREA
        local x,z=x0+(cursor%WIDTH)-R,z0+(cursor//WIDTH)-R
        local c=W.chunk(x//16,z//16)
        if c and c.lit and c.built then
            if T.meltColumn(c,x,z,winter,change,manual) then return end
            if (winter or manual and strength>0) and random() < (0.035+strength*.32) and Precip.biome(x,z)~="desert"
                and T.accumulate(x,z,strength,change,player,false,not winter) then return end
        end
    end
end
return T
