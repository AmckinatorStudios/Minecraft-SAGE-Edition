-- Minecraft Java 1.9 LayerHeldItem and model-display transforms.
local M=require "mat"
local B=require "blocks"
local H={}
local function profile(rx,ry,rz,x,y,z,s) return {rx,ry,rz,x/16,y/16,z/16,s} end
-- Left falls back to the right model's entry when the model does not
-- define thirdperson_lefthand; the renderer flips X offset and Y/Z angles.
local presets={
    block={profile(75,45,0,0,2.5,0,.375)},
    chest={profile(75,315,0,0,2.5,0,.375)},
    generated={profile(0,0,0,0,3,1,.55)},
    tool={profile(0,-90,55,0,4,.5,.85),profile(0,90,-55,0,4,.5,.85)},
    rod={profile(0,90,55,0,4,2.5,.85),profile(0,-90,-55,0,4,2.5,.85)},
    bow={profile(-80,260,-40,-1,-2,2.5,.9),profile(-80,-280,40,-1,-2,2.5,.9)}
}
function H.profile(id,side)
    local d=B.byId[id]
    local kind=d.name=="chest" and "chest"
        or d.bow and "bow"
        or d.name=="carrot_on_a_stick" and "rod"
        or (d.isBlock and d.draw~="cross" and d.draw~="torch" and d.draw~="ladder" and d.draw~="pane") and "block"
        or not d.isBlock and (d.tool or d.name=="stick") and "tool"
        or "generated"
    local p=presets[kind]
    return side=="off" and p[2] or p[1],kind
end
function H.anchor(side,sneak)
    local m=M.identity()
    -- The arm bone is already in SAGE coordinates; append D mapping from
    -- Minecraft arm-local (+Y down) to this bone (+Y up, player right +X).
    M.scale(m,-1,-1,1)
    M.translate(m,0,.2*sneak,0)
    M.rotate(m,-90,1,0,0)
    M.rotate(m,180,0,1,0)
    M.translate(m,(side=="off" and -1 or 1)/16,2/16,-10/16)
    return m
end
function H.matrix(id,side,sneak)
    local m=H.anchor(side,sneak)
    local p,kind=H.profile(id,side)
    local h=side=="off" and -1 or 1
    M.translate(m,h*p[4],p[5],p[6])
    M.rotate(m,h*p[2],0,1,0)
    M.rotate(m,p[1],1,0,0)
    M.rotate(m,h*p[3],0,0,1)
    M.scale(m,p[7])
    -- Block meshes already use centred baked-model coordinates. Our shared
    -- 2D extrusion has its lower-right origin on +Z: rotate that basis (not
    -- the UVs and not a negative scale) and centre at half the thickness.
    if kind~="block" and kind~="chest" then
        M.rotate(m,180,0,1,0)
        M.translate(m,-.5,-.5,1/32)
    end
    return m
end
return H

