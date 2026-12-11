local T = {}
local W, B = require "world", require "blocks"
local P, C, M = require "player", require "playercamera", require "mat"

function T.selfCheck()
    local get, meta = W.get, W.meta
    local x, y, z, yaw, pitch = P.pos.x, P.pos.y, P.pos.z, P.yaw, P.pitch
    local vx, vy, vz = P.vel.x, P.vel.y, P.vel.z
    local g, fly, sneak, sprint, timer, fall, walk = P.onGround,P.flying,P.sneaking,P.sprinting,P.sprintTimer,P.fallDistance,P.walkDist
    local hud = require "hud"
    local food, exhaustion = hud.food, hud.exhaustion
    local function close(a,b) return math.abs(a-b) < 1e-5 end
    local cells = {}
    local function key(x,y,z) return x..":"..y..":"..z end
    local function put(x,y,z,id,m) cells[key(x,y,z)] = {id,m or 0} end
    W.get = function(x,y,z) return (cells[key(x,y,z)] or {})[1] or 0 end
    W.meta = function(x,y,z) return (cells[key(x,y,z)] or {})[2] or 0 end
    local function run()
        local stone, glass = B.byName.stone.id, B.byName.glass.id
        local stairs, slab
        for id, b in pairs(B.byId) do
            if b.shape == "stairs" then stairs = stairs or id end
            if b.shape == "slab" then slab = slab or id end
        end
        local neutral = {forward=0,strafe=0}
        local forward = {forward=1,strafe=0,sprintDown=true}
        local function spawn(x,y,z,yaw)
            P.flying = false
            P.spawnAt(x,y,z); P.yaw,P.pitch=yaw or 0,0
            hud.food,hud.exhaustion=20,0
        end
        assert(P.WIDTH == 0.6 and P.HEIGHT == 1.8 and P.EYE == 1.62,"collider")
        local samples = {}
        for _, rate in ipairs({20,60,144}) do
            cells = {}
            -- Real compound stair boxes: each cell drops by one block,
            -- with its high (west) and low (east) half in succession.
            for i=0,13 do put(i,85-i,0,stairs,1) end
            spawn(0.25,86,0.5,270)
            for _=1,4 do P.advance(neutral,0.05,function() end) end
            local lostGround, impacts = false, 0
            local min, maxDrop = P.pos.y, 0
            for _=1,rate*2 do
                P.advance(forward,1/rate,function(f) if f>3 then impacts=impacts+1 end end,
                    function(_,_,_,dy)
                        if not P.onGround then lostGround=true end
                        maxDrop=math.max(maxDrop,-dy)
                    end)
                min = math.min(min,P.pos.y)
                local px,py,pz=P.viewPosition()
                local ex,ey,ez=P.viewEye()
                assert(close(px,ex) and close(pz,ez) and close(ey-py,1.62),"camera detaches from body")
            end
            assert(min<80 and lostGround and impacts==0 and maxDrop<0.49,"stair descent @"..rate..
                   " min="..min.." maxDrop="..maxDrop.." damaging landings="..impacts)
            samples[#samples+1]={P.pos.x,P.pos.y}
        end
        assert(close(samples[1][1],samples[3][1]) and close(samples[1][2],samples[2][2]),"FPS changed movement")
        -- Abrupt full-block descent and a long drop remain actual flight.
        cells = {}
        for xx=0,10 do put(xx,79,0,stone) end
        put(0,84,0,stone)
        spawn(0.5,85,0.5,270)
        for _=1,4 do P.advance(neutral,.05,function() end) end
        local damage, events, air = 0,0,false
        for _=1,90 do
            local input = P.pos.x<2 and forward or neutral
            P.advance(input,1/60,function(d) damage=math.max(0,math.ceil(d-3));events=events+1 end,
                      function() air=air or not P.onGround end)
        end
        assert(air and events==1 and damage==2,"real ledge fall: "..damage.." damage, "..events.." landings")
        spawn(2.5,80,.5)
        for _=1,4 do P.advance(neutral,.05,function() end) end
        P.advance({forward=0,strafe=0,sneak=true},.05,function() end)
        P.advance(neutral,.025,function() end)
        local _,ey=P.viewEye()
        local _,feet=P.viewPosition()
        assert(close(ey-feet,1.58) and P.sneaking,"sneaking eye interpolation")
        P.look(-400,80,.15)
        assert(close(P.yaw,60) and close(P.pitch,12),"mouse not applied immediately")
        C.reset();C.tick({sprinting=true})
        assert(close(C.fov(70,.5,false),72.625),"sprint FoV ramp")
        C.tick({sprinting=false})
        assert(C.fov(70,1,false)<75.25,"stop sprint FoV ramp")
        local anim={bobbing=function() return -.5,.1,0 end}
        local on,off=C.bobMatrix(anim,true),C.bobMatrix(anim,false)
        assert(close(on[4],-.05) and close(off[4],0) and close(off[6],1),"bobbing toggle")
        cells={}
        local function pose(mode)
            return C.localPose(.5,81.62,.5,80,0,0,-1,0,0,mode,off,0)
        end
        local a,b,c=pose(0),pose(1),pose(2)
        assert(close(a[8],1.62) and close(a[12],0) and close(b[12],4) and close(c[12],-4) and close(c[11],-1),"three modes")
        put(0,81,2,glass)
        put(0,81,-2,slab,1)
        assert(pose(1)[12]<1.5 and pose(2)[12]>-1.5,"glass and slab collision")
        put(0,81,-2,slab,0)
        local aboveSlab = C.localPose(.5,81.72,.5,80.1,0,0,-1,0,0,2,off,0)
        assert(close(aboveSlab[12],-4),"camera clipped by genuinely empty half of slab")
        return "stairs20/60/144 fall eye sneak input FOV bob F5 glass slab"
    end
    local ok,res = pcall(run)
    W.get,W.meta=get,meta
    P.spawnAt(x,y,z)
    P.yaw,P.pitch=yaw,pitch
    P.vel.x,P.vel.y,P.vel.z=vx,vy,vz
    P.onGround,P.flying,P.sneaking,P.sprinting,P.sprintTimer,P.fallDistance,P.walkDist=g,fly,sneak,sprint,timer,fall,walk
    hud.food,hud.exhaustion=food,exhaustion
    C.reset()
    return "CAMERACHECK: " .. (ok and "PASS " or "FAIL ") .. tostring(res)
end
return T

