-- Steve geometry and limb pivots, with the supplied legacy 64x32 skin.
local Mat, Light, Bind = require "mat", require "lightmap", require "avatarbind"
local H, meshes = {}, {}
local MAT="assets/materials/herobrine.sagemat"
local parts={"Head","Body","Right Arm","Left Arm","Right Leg","Left Leg"}
local mirror={["Left Arm"]="Right Arm",["Left Leg"]="Right Leg"}
local function make(part)
    if meshes[part] then return meshes[part] end
    local reflect=mirror[part]~=nil
    local face=Bind[mirror[part] or part]
    local pts,normal,uv,indices={},{},{},{}
    -- Supplied skin has an entirely transparent hat layer; no overlay geometry needed.
    for row=2,7 do
        local q,k=face[row],#pts//3
        for v=0,3 do
            pts[#pts+1]=(reflect and -1 or 1)*q[4+v*3]
            pts[#pts+1]=q[5+v*3]; pts[#pts+1]=q[6+v*3]
            normal[#normal+1]=(reflect and -1 or 1)*q[1]
            normal[#normal+1]=q[2]; normal[#normal+1]=q[3]
            uv[#uv+1]=q[16+2*(v%2)]
            -- Avatar bind rows are normalized to 64 px; legacy skin is 32 px high.
            uv[#uv+1]=1-2*q[17+2*(v//2)]
        end
        for _,i in ipairs(reflect and {1,2,3,3,2,4} or {1,3,2,3,4,2}) do indices[#indices+1]=k+i end
    end
    local m=mesh()
    m.arrays{position=pts,normal=normal,uv=uv,index=indices}
    meshes[part]=m
    return m
end
local function create()
    local v={root=SpawnObject(""),parts={}}
    for _,part in ipairs(parts) do
        local o=SpawnObject("")
        o:SetParent(v.root)
        make(part).apply(o)
        SetMaterial(o,MAT)
        o.Transform.Position=Vec3(table.unpack(Bind[part][1]))
        local r=o:GetRenderer()
        if r then r.CastShadows=false end
        v.parts[part]=o
    end
    return v
end
function H.remove(v)
    if v.model and v.model.root:Valid() then DestroyObject(v.model.root) end
    v.model=nil
end
local function lerp(a,b,t) return a+(b-a)*t end
local function wrap(x) return (x+180)%360-180 end
local function angle(a,b,t) return a+wrap(b-a)*t end
local function pose(part,x,y,z)
    part.Transform.Rotation=Vec3(Mat.eulerOf(Mat.modelRotation(-x,-y,z)))
end
function H.present(v,f)
    f=math.max(0,math.min(1,f or 0))
    v.model=v.model or create()
    local m=v.model
    local x,y,z=lerp(v.px or v.x,v.x,f),lerp(v.py or v.y,v.y,f),lerp(v.pz or v.z,v.z,f)
    local yaw=angle(v.prevYaw or v.yaw or 0,v.yaw or 0,f)
    local hy=angle(v.prevHeadYaw or v.headYaw or yaw,v.headYaw or yaw,f)
    local pitch=lerp(v.prevPitch or v.pitch or 0,v.pitch or 0,f)
    if m.x~=x or m.y~=y or m.z~=z then
        m.root.Transform.Position=Vec3(x,y,z); m.x,m.y,m.z=x,y,z
    end
    if m.yaw~=yaw then m.root.Transform.Rotation=Vec3(0,yaw,0); m.yaw=yaw end
    local a=lerp(v.prevAmount or v.amount or 0,v.amount or 0,f)
    local p=v.prevPhase and lerp(v.prevPhase,v.phase or 0,f) or (v.phase or 0)+f*a
    local walk=math.cos(p*.6662)*a
    local age=(v.age or 0)+f
    local breath=math.sin(age*.067)*.05
    local roll=(math.cos(age*.09)+1)*.05
    pose(m.parts.Head,-math.rad(pitch),-math.rad(wrap(hy-yaw)),0)
    pose(m.parts["Right Arm"],-walk+breath,0,roll)
    pose(m.parts["Left Arm"],walk-breath,0,-roll)
    pose(m.parts["Right Leg"],walk*1.4,0,0)
    pose(m.parts["Left Leg"],-walk*1.4,0,0)
    local sky,block=Light.levels(x,y+1.35,z)
    if m.sky~=sky or m.block~=block then
        for _,o in pairs(m.parts) do Light.applyLevels(o,sky,block) end
        m.sky,m.block=sky,block
    end
end
return H
