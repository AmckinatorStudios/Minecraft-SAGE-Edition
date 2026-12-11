local Bind,Light=require("avatarbind"),require("lightmap")
local Mat,Held,Hand=require("mat"),require("avatarheld"),require("hand")
local M,meshes={},{}
local function create()
    require("avatarskin").standardName()
    local model={root=SpawnObject("LAN Player"),parts={},items={},phase=0}
    for name,geometry in pairs(Bind) do
        if not meshes[name] then
            local p,n,uv,ix={},{},{},{}
            for i=2,#geometry do
                local q,k=geometry[i],#p//3
                for v=0,3 do
                    for axis=1,3 do p[#p+1]=q[3+v*3+axis];n[#n+1]=q[axis] end
                    uv[#uv+1]=q[16+2*(v%2)];uv[#uv+1]=1-q[17+2*(v//2)]
                end
                for _,j in ipairs({1,3,2,3,4,2}) do ix[#ix+1]=k+j end
            end
            local m=mesh();m.arrays{position=p,normal=n,uv=uv,index=ix};meshes[name]=m
        end
        local part=SpawnObject("LAN "..name);part:SetParent(model.root)
        meshes[name].apply(part);SetMaterial(part,"assets/materials/coop_player.sagemat")
        part.Transform.Position=Vec3(table.unpack(geometry[1]));model.parts[name]=part
    end
    return model
end
function M.present(p,dt)
    if not p.model then p.model=create();p.model.root.Transform.Position=Vec3(p.x,p.y,p.z) end
    local m=p.model
    local tr=m.root.Transform;local at=tr.Position
    local alpha=math.min(1,dt*15)
    local body=p.body or p.yaw
    local main,off=p.held or 0,p.offHeld or 0
    local mu,ou=p.use,p.offUse
    local function flag(id,u) return id==0 and 0 or u and u.action=="block" and 3 or 1 end
    local bow=mu and mu.action=="bow" and "main" or ou and ou.action=="bow" and "off" or nil
    m.phase=m.phase+dt*(p.walking or 0)*2.5
    local a=require("avatar").bipedAngles(p.phase or m.phase,p.amount or math.min(1,(p.walking or 0)/4),
        p.age or 0,-(p.yaw-body),-(p.pitch or 0),p.swing or 0,p.sneak or 0,flag(main,mu),bow,flag(off,ou),p.offSwing or 0)
    tr.Position=Vec3(at.x+(p.x-at.x)*alpha,at.y+(p.y-(12-a.legPY)/16-at.y)*alpha,at.z+(p.z-at.z)*alpha)
    tr.Rotation=Vec3(0,body,0)
    local function pose(name,x,y,z,dx,dy,dz)
        local part,bind=m.parts[name],Bind[name][1]
        part.Transform.Position=Vec3(bind[1]-(dx or 0)/16,bind[2]-(dy or 0)/16,bind[3]+(dz or 0)/16)
        part.Transform.Rotation=Vec3(Mat.eulerOf(Mat.modelRotation(-x,-y,z)))
    end
    pose("Head",a.headX,a.headY,0,0,a.headPY,0);pose("Body",a.bodyX,a.bodyY,0)
    pose("Right Arm",a.rArmX,a.rArmY,a.rArmZ,a.rArmPX+5,0,a.rArmPZ)
    pose("Left Arm",a.lArmX,a.lArmY,a.lArmZ,a.lArmPX-5,0,a.lArmPZ)
    pose("Right Leg",a.rLegX,0,0,0,a.legPY-12,a.legPZ);pose("Left Leg",a.lLegX,0,0,0,a.legPY-12,a.legPZ)
    local sky,block=Light.levels(p.x,p.y+1.35,p.z)
    for _,part in pairs(m.parts) do Light.applyLevels(part,sky,block) end
    for _,side in ipairs({"main","off"}) do
        local id,u=side=="main" and main or off,side=="main" and mu or ou
        local item=m.items[side]
        if id~=0 then
            if not item then
                item={obj=SpawnObject("LAN held item")};item.obj:SetParent(m.parts[side=="main" and "Right Arm" or "Left Arm"]);m.items[side]=item
            end
            local want=id
            if u and u.action=="bow" then
                local ticks=u.max-u.count;local B=require "blocks"
                want=ticks>=18 and B.byName.bow_pulling_2.id or ticks>=13 and B.byName.bow_pulling_1.id or ticks>0 and B.byName.bow_pulling_0.id or id
            end
            local key=Hand.meshKey(want)
            if item.key~=key then Hand.setItemMesh(item.obj,want);item.key=key end
            item.obj:GetRenderer().Layer="default"
            Mat.applyTo(item.obj,Held.matrix(id,side,p.sneak or 0));Light.applyLevels(item.obj,sky,block)
        elseif item then item.obj:GetRenderer().Layer="avatar_hidden" end
    end
end
return M
