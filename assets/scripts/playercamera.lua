-- Camera rig: the only position source is the physics snapshot. View effects
-- are composed afterward and never feed back into motion, input or picking.
local M = require "mat"
local W = require "world"
local Bounds = require "bounds"

local C = {}
local previousFov, currentFov = 1, 1
local THIRD_REACH, PROBE = 4, 0.17

function C.reset()
    previousFov, currentFov = 1, 1
end

function C.tick(P, bowTicks)
    local target = (P.flying and 1.1 or 1) * (P.sprinting and 1.15 or 1)
    if bowTicks then
        local q = math.min(1, math.max(0, bowTicks / 20))
        target = target * (1 - 0.15 * q * q)
    end
    previousFov = currentFov
    currentFov = math.max(0.1, math.min(1.5, (currentFov + target) * 0.5))
end

function C.fov(base, partial, water)
    local f = base * (previousFov + (currentFov - previousFov) * partial)
    return water and f * (60 / 70) or f
end

function C.bobMatrix(anim, enabled)
    local m = M.identity()
    if enabled == false then return m end
    local distance, amplitude, airbornePitch = anim.bobbing()
    local phase = distance * math.pi
    local sin = math.sin(phase)
    M.translate(m, sin * amplitude * 0.5, -math.abs(math.cos(phase) * amplitude), 0)
    M.rotate(m, sin * amplitude * 3, 0, 0, 1)
    M.rotate(m, math.abs(math.cos(phase - 0.2) * amplitude) * 5, 1, 0, 0)
    M.rotate(m, airbornePitch, 1, 0, 0)
    return m
end

-- Center and corner probes like the original, but using the actual solid
-- voxel shapes instead of visual opacity. This also clips on glass and slabs.
local function enters(box, x, y, z, ox, oy, oz, dx, dy, dz, dist, s)
    local px, py, pz = ox + s[1], oy + s[2], oz + s[3]
    local t = Bounds.rayBox(box, x, y, z, px, py, pz, dx, dy, dz, dist)
    if t and (t > 1e-6 or s[1] == 0 and s[2] == 0 and s[3] == 0) then return t end
    -- A corner already in the adjacent wall should not pin a camera
    -- backed into an open corridor; the center ray is always checked.
end

local probes = {{0,0,0}}
for x = -1, 1, 2 do for y = -1, 1, 2 do for z = -1, 1, 2 do
    probes[#probes+1] = {x*PROBE, y*PROBE, z*PROBE}
end end end

function C.clip(ex, ey, ez, dx, dy, dz)
    local reach = THIRD_REACH
    local tx, ty, tz = ex+dx*reach, ey+dy*reach, ez+dz*reach
    for z = math.floor(math.min(ez,tz)-PROBE), math.floor(math.max(ez,tz)+PROBE) do
        for x = math.floor(math.min(ex,tx)-PROBE), math.floor(math.max(ex,tx)+PROBE) do
            -- Include collision shapes up to half a block above their cell.
            for y = math.floor(math.min(ey,ty)-PROBE-0.5), math.floor(math.max(ey,ty)+PROBE) do
                local id = W.get(x,y,z)
                if id ~= 0 then
                    local boxes = Bounds.collision(id, W.meta(x,y,z), x,y,z)
                    for _, box in ipairs(boxes) do for _, offset in ipairs(probes) do
                        local t = enters(box,x,y,z,ex,ey,ez,dx,dy,dz,reach,offset)
                        if t then reach = math.max(0, t - 0.025) end
                    end end
                    if reach == 0 then return 0 end
                end
            end
        end
    end
    return reach
end

function C.localPose(ex, ey, ez, feetY, dx, dy, dz, yaw, pitch, mode, bob, hurt)
    local m = M.identity()
    local x, y, z = 0, ey - feetY, 0
    if mode ~= 0 then
        local sign = mode == 1 and -1 or 1
        dx, dy, dz = dx * sign, dy * sign, dz * sign
        local d = C.clip(ex,ey,ez,dx,dy,dz)
        local r = math.rad(yaw)
        x, y, z = (dx * math.cos(r) - dz * math.sin(r)) * d, y + dy*d,
                  (dx * math.sin(r) + dz * math.cos(r)) * d
    end
    M.translate(m,x,y,z)
    if mode == 2 then
        M.rotate(m,180,0,1,0)
        M.rotate(m,-pitch,1,0,0)
    else
        M.rotate(m,pitch,1,0,0)
    end
    local effect = M.inverseRigid(bob)
    M.rotate(effect,-hurt,0,0,1)
    return M.mul(m,effect)
end

return C

