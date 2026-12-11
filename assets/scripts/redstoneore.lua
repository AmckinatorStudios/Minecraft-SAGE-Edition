local W, B = require "world", require "blocks"
local R = {}
R.OFF, R.ON = B.byName.redstone_ore.id, B.byName.lit_redstone_ore.id

-- Stable block identity for block items and the mining animation.
function R.base(id)
    return id == R.ON and R.OFF or id
end

local faces = {{2,1},{2,-1},{3,1},{3,-1},{1,1},{1,-1}}
function R.particles(x, y, z, random)
    random = random or math.random
    local out = {}
    local base = {x,y,z}
    for _,f in ipairs(faces) do
        local axis, sign = f[1], f[2]
        local n = {x,y,z}
        n[axis] = n[axis] + sign
        if not B.opaque[W.get(n[1],n[2],n[3])] then
            local p = {x+random(), y+random(), z+random()}
            p[axis] = base[axis] + (sign > 0 and 1 or 0) + sign / 16
            out[#out+1] = {x=p[1], y=p[2], z=p[3],
                vx=(random()-.5)*.026, vy=(random()-.5)*.026, vz=(random()-.5)*.026,
                life=math.floor(8/(.2+.8*random())), size=.12+.09*random(),
                r=(.8+.2*random())*(.6+.4*random()), g=0, b=0}
        end
    end
    return out
end

function R.display(x, y, z)
    return require("pfx").spawn("reddust", R.particles(x,y,z))
end

function R.touch(x, y, z)
    local id = W.get(x,y,z)
    if id == R.OFF then
        if not require("interact").setBlock(x,y,z,R.ON) then return false end
    elseif id ~= R.ON then return false end
    R.display(x,y,z)
    return true
end

function R.touchTarget(t)
    if not t or R.base(t.id) ~= R.OFF or not R.touch(t.x,t.y,t.z) then return false end
    t.id = R.ON
    return true
end

function R.randomTick(x, y, z)
    if W.get(x,y,z) ~= R.ON then return false end
    return require("interact").setBlock(x,y,z,R.OFF)
end

-- Match the local client random-display sampling distribution without
-- raycasting, scanning a volume, or spawning one scene object per particle.
function R.displayChance(x, y, z, px, py, pz)
    local a = 16-math.abs(x-px)
    local b = 16-math.abs(y-py)
    local c = 16-math.abs(z-pz)
    if math.min(a,b,c) <= 0 then return 0 end
    return 1-(1-a*b*c/16777216)^1000
end

-- Trigger once on entering the support block, or on movement if it
-- has gone inactive again. Standing still does not refresh the ore.
function R.walk(P, dx, dz)
    if not P.onGround or P.flying or P.inWater or dx*dx+dz*dz <= 1e-9 then
        return
    end
    local p = P.pos
    local x,y,z = math.floor(p.x), math.floor(p.y-.001), math.floor(p.z)
    local different = x ~= math.floor(p.x-dx) or z ~= math.floor(p.z-dz)
    if W.get(x,y,z) == R.OFF or different then R.touch(x,y,z) end
end

return R