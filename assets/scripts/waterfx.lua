-- Camera immersion and bounded local water effects. Gameplay air has its
-- own 20 TPS clock in player.lua; this visual transition never changes it.
local W = require "world"
local B = require "blocks"
local Pfx = require "pfx"
local Snd = require "sounds"
local WaterFx = {}
local AIR, WATER = 0, 11
local floor, min, max, sqrt = math.floor, math.min, math.max, math.sqrt
local overlay, wet, ticks, move, nextFlow, depth = nil,false,0,0,0,0
local facingUnder = false
local waterMaterial = "assets/materials/water.sagemat"
local function selectWaterFace(inside)
    if facingUnder==inside then return end
    material.Set(waterMaterial,"cull",inside and "front" or "back")
    facingUnder=inside
end
local path = "assets/textures/fluid/underwater.png"
-- Private RNG: particle settings must not change unrelated gameplay RNG.
local seed = 168491
local function random()
    seed = (1664525 * seed + 1013904223) & 0xffffffff
    return seed / 4294967296
end
local function varied(amp) return (random() - 0.5) * 2 * amp end
local function particle(list,x,y,z,vx,vy,vz,life,size,a)
    list[#list+1] = {x=x,y=y,z=z,vx=vx,vy=vy,vz=vz,life=life,size=size,a=a}
end

function WaterFx.onDrown(x,y,z)
    local bubbles={}
    for _=1,8 do particle(bubbles,x+varied(.3),y+varied(.25),z+varied(.3),
        varied(.015),.025+random()*.04,varied(.015),8+floor(random()*6),.12) end
    Pfx.spawn("waterBubble",bubbles)
end

function WaterFx.reset()
    wet,ticks,move,nextFlow,depth=false,0,0,0,0
    if overlay then overlay.root.visible=false end
    selectWaterFace(false)
    for _,kind in ipairs({"waterSplash","waterBubble","waterMotes","waterDrip"}) do Pfx.clear(kind) end
end

local function splash(P)
    local p,v=P.pos,P.vel
    local energy=sqrt(v.x*v.x*.2+v.y*v.y+v.z*v.z*.2) / 20
    local volume=min(1,energy*.2)
    Snd.waterSplash(p.x,p.y,p.z,volume)
    local size = P.WIDTH or .6
    local y = (P.waterTop or p.y) + .015
    local bubbles, splashes={},{}
    for _=1,floor(1+size*20) do
        particle(bubbles,p.x+varied(size),y-.08,p.z+varied(size),v.x*.05,.03+random()*.075,v.z*.05,7+floor(random()*7),.11)
        particle(splashes,p.x+varied(size),y,p.z+varied(size),v.x*.05+varied(.035),.08+random()*min(.35,.09+energy*.7),v.z*.05+varied(.035),8+floor(random()*9),.11)
    end
    Pfx.spawn("waterBubble",bubbles)
    Pfx.spawn("waterSplash",splashes)
end

function WaterFx.tick(P,dx,dz)
    ticks=ticks+1
    local p,v=P.pos,P.vel
    if P.inWater and not wet and ticks>1 and not P.flying then splash(P) end
    wet=P.inWater
    if wet and not P.flying then
        move=move+sqrt(dx*dx+dz*dz+(v.y*.05)^2)*.6
        if move>=1 then
            move=move%1
            Snd.waterSwim(p.x,p.y,p.z,min(1,sqrt(v.x*v.x*.2+v.y*v.y+v.z*v.z*.2)*.0175))
            if P.headInWater then
                local x,y,z=P.eye()
                local bubbles={}
                particle(bubbles,x+varied(.15),y-.26,z+varied(.15),0,.018,0,7,.08)
                Pfx.spawn("waterBubble",bubbles)
            end
        end
    else move=0 end

    -- Bounded equivalent of the vanilla random display tick around the viewer.
    -- No searches through the volume of an ocean and no sounds per water cell.
    if ticks%2~=0 then return end
    local F=require "fluidinteraction"
    local px,py,pz=floor(p.x),floor(p.y+1),floor(p.z)
    local motes, drips
    for i=1,8 do
        local range=i<=4 and 4 or 9
        local x,y,z=px+floor(varied(range)+.5),py+floor(varied(4)+.5),pz+floor(varied(range)+.5)
        if W.get(x,y,z)==WATER then
            local level=W.meta(x,y,z)&15
            if level~=0 and level<8 and ticks>=nextFlow and random()<.15 then
                Snd.waterFlow(x+.5,y+.5,z+.5)
                nextFlow=ticks+34+floor(random()*24)
            end
            local xx,yy,zz=x+random(),y+random(),z+random()
            if i<=4 and F.point(xx,yy,zz) then
                motes=motes or {}
                particle(motes,xx,yy,zz,0,0,0,18+floor(random()*22),.035,.62)
            end
            if i>4 and B.opaque[W.get(x,y-1,z)] and W.get(x,y-2,z)==AIR and random()<.25 then
                drips=drips or {}
                particle(drips,x+random(),y-1.04,z+random(),0,-.01,0,10+floor(random()*10),.055)
            end
        end
    end
    if motes then Pfx.spawn("waterMotes",motes) end
    if drips then Pfx.spawn("waterDrip",drips) end
end

local function makeOverlay()
    local U=require "ui"
    local root=U.screen("Underwater overlay",3)
    local clip=ui.container{parent=root,name="Screen clip",anchor="top_left",stretch="both",clip=true}
    -- The wrapper's image() uses Fill; the low-level Image part provides
    -- reusable tile repeat counts without per-tile elements.
    local tex=U.base(clip,"Water distortion","top_left",0,0,10,10)
    tex.e.TexturePath=path
    tex.e.Fit="tile"
    tex.e.Filter="nearest"
    tex.e.Repeat=Vec2(5,5)
    overlay={root=root,tex=tex}
end

function WaterFx.present(dt,x,y,z,yaw,pitch,showOverlay)
    local F=require "fluidinteraction"
    local inside=F.point(x,y,z)
    selectWaterFace(inside)
    local mix=inside and 1 or 0
    local amount=min(1,max(0,dt)*20)
    depth=depth+(mix-depth)*amount
    if math.abs(depth-mix)<.005 then depth=mix end
    local draw=showOverlay and depth>.005
    if not draw then if overlay then overlay.root.visible=false end; return end
    if not overlay then makeOverlay() end
    overlay.root.visible=true
    local size=ui.size()
    local tw,th=size.x/4,size.y/4
    local ow,oh=tw*5,th*5
    -- Original yaw/pitch UV drift, expressed as a constrained slide under a clip.
    local ox,oy=-(yaw/64%1)*tw,-(pitch/64%1)*th
    if ox~=overlay.x or oy~=overlay.y or ow~=overlay.w or oh~=overlay.h then
        overlay.x,overlay.y,overlay.w,overlay.h=ox,oy,ow,oh
        overlay.tex.place(ox,oy,ow,oh)
    end
    local bx,by,bz=floor(x),floor(y),floor(z)
    local light=max((W.sky(bx,by,bz) or 0)*(require("sky").daylight or 1),W.blockLight(bx,by,bz) or 0)/15
    local lum=.22+.78*light
    if lum~=overlay.lum or depth~=overlay.depth then
        overlay.lum,overlay.depth=lum,depth
        overlay.tex.e.Color=Vec4(lum,lum,lum,.5*depth)
    end
end

function WaterFx.depth() return depth end
return WaterFx