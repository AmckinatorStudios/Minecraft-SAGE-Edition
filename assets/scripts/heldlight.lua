-- OptiFine-style moving block light: visual only; no changes to chunk data.
local H = {}
local B = require "blocks"
local torch = B.byName.torch
local materials = {"assets/materials/chunk.sagemat", "assets/materials/water.sagemat"}
local x, y, z, strength

function H.update(player, heldId)
    local nx, ny, nz, n = 0, 0, 0, 0
    if heldId == torch.id then
        nx, ny, nz = player.eye()
        ny = ny - 0.25
        n = torch.light
    end
    if nx == x and ny == y and nz == z and n == strength then return end
    x, y, z, strength = nx, ny, nz, n
    local v = Vec4(x, y, z, strength)
    for _, material in ipairs(materials) do SetMaterialParam(material, "uHeldLight", v) end
end
return H
