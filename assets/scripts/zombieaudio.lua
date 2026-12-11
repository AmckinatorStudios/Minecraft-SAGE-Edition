-- Adult zombie sound events and timing, modeled on Java Edition 1.9.
local Sounds = require "sounds"
local A = {}
local rand, floor = math.random, math.floor
local AMBIENT, STEP, HURT, DEATH =
    "entity.zombie.ambient", "entity.zombie.step", "entity.zombie.hurt", "entity.zombie.death"
Sounds.EVENTS[AMBIENT] = {"mob/zombie/say", 3, "hostile"}
Sounds.EVENTS[STEP]    = {"mob/zombie/step", 5, "hostile"}
Sounds.EVENTS[HURT]    = {"mob/zombie/hurt", 2, "hostile"}
Sounds.EVENTS[DEATH]   = {"mob/zombie/death", 0, "hostile"}

local function voice(event, v)
    return Sounds.event(event, v.x, v.y, v.z, 1, 1 + (rand() - rand()) * .2)
end

-- Call exactly once per 20 TPS step; walked is the actual horizontal delta
-- after collision, not intended travel. First footfall at 1 / .6 blocks.
function A.tick(v, walked, grounded, wet)
    local age = v.zombieTalk or 0
    if rand(0,999) < age then
        v.zombieTalk = -80
        voice(AMBIENT, v)
    else
        v.zombieTalk = age + 1
    end
    local dist = (v.zombieStride or 0) + (walked or 0) * .6
    v.zombieStride = dist
    local nextStep = v.zombieNextStep or 1
    if grounded and not wet and dist > nextStep then
        v.zombieNextStep = floor(dist) + 1
        Sounds.event(STEP, v.x, v.y, v.z, .15, 1)
    end
end

function A.hurt(v)
    v.zombieTalk = -80
    return voice(HURT, v)
end

function A.death(v)
    if v.zombieDeathSound then return false end
    v.zombieDeathSound = true
    return voice(DEATH, v)
end

return A

