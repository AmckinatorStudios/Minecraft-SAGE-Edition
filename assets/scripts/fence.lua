local B=require "blocks"
local W=require "world"
local models=require "fencemodels"
local F={}
local dirs={{-1,0,1,4},{1,0,2,3},{0,-1,4,6},{0,1,8,5}}
local fence,gate=15,16
local norm={{0,1,0},{0,-1,0},{1,0,0},{-1,0,0},{0,0,1},{0,0,-1}}
local axes={2,2,1,1,3,3}
local corners={
    {{0,1,0},{0,1,1},{1,1,1},{1,1,0}},{{0,0,0},{1,0,0},{1,0,1},{0,0,1}},
    {{1,0,0},{1,1,0},{1,1,1},{1,0,1}},{{0,0,0},{0,0,1},{0,1,1},{0,1,0}},
    {{0,0,1},{1,0,1},{1,1,1},{0,1,1}},{{0,0,0},{0,1,0},{1,1,0},{1,0,0}}
}
-- Rotate both geometry and the face's UV-bearing vertices, not just its AABB.
local function rotate(x,z,k,center)
    if k==1 then return center-z,x elseif k==2 then return center-x,center-z
    elseif k==3 then return z,center-x end
    return x,z
end
local function faceRotation(fi,k)
    local n=norm[fi]; local x,z=rotate(n[1],n[3],k,0)
    return x==1 and 3 or x==-1 and 4 or z==1 and 5 or z==-1 and 6 or fi
end
local function parts(base,k,rails)
    local out={}
    for _,p in ipairs(base) do
        local a=p[1]
        local x,z=rotate(a[1],a[3],k,16)
        local xx,zz=rotate(a[4],a[6],k,16)
        out[#out+1]={b={math.min(x,xx),a[2],math.min(z,zz),math.max(x,xx),a[5],math.max(z,zz)},
                     src=a, faces=p[2], k=k, rails=rails}
    end
    return out
end
local function subdivide(r, u0,v0,u1,v1, out)
    local a,b,c,d=math.max(r[1],u0),math.max(r[2],v0),math.min(r[3],u1),math.min(r[4],v1)
    if a>=c or b>=d then out[#out+1]=r;return end
    if r[1]<a then out[#out+1]={r[1],r[2],a,r[4]} end
    if c<r[3] then out[#out+1]={c,r[2],r[3],r[4]} end
    if r[2]<b then out[#out+1]={a,r[2],c,b} end
    if d<r[4] then out[#out+1]={a,d,c,r[4]} end
end
local function atlasUV(fi,x,y,z)
    if fi==1 then return x,z elseif fi==2 then return x,1-z
    elseif fi==3 then return 1-z,1-y elseif fi==4 then return z,1-y
    elseif fi==5 then return x,1-y end
    return 1-x,1-y
end
local function compile(pp)
    local q,boxes={},{}
    for i,p in ipairs(pp) do
        local b,src,k=p.b,p.src,p.k
        local box={}
        for a=1,6 do box[a]=b[a]/16 end
        boxes[i]=box
        for fi=1,6 do
            local tex=p.faces[fi]
            if tex then
                local dst=faceRotation(fi,k)
                local a=axes[dst];local u=a%3+1;local v=u%3+1
                local d=norm[dst][a]
                local plane=b[a+(d>0 and 3 or 0)]
                local rects={{b[u],b[v],b[u+3],b[v+3]}}
                for j,t in ipairs(pp) do
                    local c=t.b
                    if i~=j and (d>0 and c[a]<=plane and c[a+3]>plane or d<0 and c[a]<plane and c[a+3]>=plane) then
                        local rem={}
                        for _,r in ipairs(rects) do subdivide(r,c[u],c[v],c[u+3],c[v+3],rem) end
                        rects=rem
                    end
                end
                for _,r in ipairs(rects) do
                    local pts,uv={},{}
                    for index,corner in ipairs(corners[dst]) do
                        local pt={}
                        pt[a]=plane;pt[u]=r[corner[u]==0 and 1 or 3];pt[v]=r[corner[v]==0 and 2 or 4]
                        local x,z=rotate(pt[1],pt[3],(-k)&3,16)
                        local s,t=atlasUV(fi,(x-src[1])/(src[4]-src[1]),(pt[2]-src[2])/(src[5]-src[2]),(z-src[3])/(src[6]-src[3]))
                        pts[index]={pt[1]/16,pt[2]/16,pt[3]/16}
                        uv[index]={(tex[1]+(tex[3]-tex[1])*s)/16,1-(tex[2]+(tex[4]-tex[2])*t)/16}
                    end
                    local cull=tex[5]>0 and faceRotation(tex[5],k) or nil
                    q[#q+1]={face=dst,pts=pts,uv=uv,cull=cull,rail=p.rails and fi==6}
                end
            end
        end
    end
    return {quads=q,boxes=boxes}
end
local fences,gates,hulls={},{},{}
local post={6/16,0,6/16,10/16,1.5,10/16}
local arms={{0,0,6/16,6/16,1.5,10/16},{10/16,0,6/16,1,1.5,10/16},
            {6/16,0,0,10/16,1.5,6/16},{6/16,0,10/16,10/16,1.5,1}}
local rotations={3,1,0,2} -- north is the unrotated rail
for m=0,15 do
    local pp=parts(models.fence_post,0)
    local boxes={post}
    for i,d in ipairs(dirs) do
        if m&d[3]~=0 then
            boxes[#boxes+1]=arms[i]
            for _,p in ipairs(parts(models.fence_side,rotations[i],true)) do pp[#pp+1]=p end
        end
    end
    fences[m],hulls[m]=compile(pp),boxes
end
local itemFence=compile(parts(models.fence_inventory,0))
for m=0,7 do
    gates[m]=compile(parts(m&4==0 and models.fence_gate_closed or models.fence_gate_open,m&3))
end
local crossX={{0,0,6/16,1,1.5,10/16}}
local crossZ={{6/16,0,0,10/16,1.5,1}}
local noCollision={}
function F.isFence(id) return B.drawKind[id]==fence end
function F.isGate(id) return B.drawKind[id]==gate end
function F.isWoodwork(id) return F.isFence(id) or F.isGate(id) end
function F.connects(id,meta,side)
    if F.isFence(id) then return true end
    if F.isGate(id) then
        -- Closed or open: posts must be on the side towards the fence.
        return ((meta or 0)&1)==(side<=2 and 0 or 1)
    end
    local d=B.byId[id]
    return d and not d.noFenceConnect and (B.opaque[id] and (not d.shape or d.shape=="mixed")
        or B.doubleShape[id] and (meta or 0)&8~=0) or false
end
function F.mask(x,y,z,get,getMeta)
    if not x then return 0 end
    get,getMeta=get or W.get,getMeta or W.meta
    local mask=0
    for i,d in ipairs(dirs) do
        local xx,zz=x+d[1],z+d[2]
        local id=get(xx,y,zz)
        if F.connects(id,(F.isGate(id) or B.doubleShape[id]) and getMeta(xx,y,zz) or 0,i) then mask=mask|d[3] end
    end
    return mask
end
function F.layout(id,meta,x,y,z)
    if F.isGate(id) then return gates[(meta or 0)&7],16+((meta or 0)&7) end
    local mask=F.mask(x,y,z)
    return fences[mask],mask
end
function F.collision(id,meta,x,y,z)
    if F.isGate(id) then
        meta=meta or 0
        return meta&4~=0 and noCollision or (meta&1==0 and crossX or crossZ)
    end
    return hulls[F.mask(x,y,z)]
end
function F.item(id) return F.isGate(id) and gates[0] or itemFence end
-- Base model opens to +Z. SAGE yaw zero looks down -Z.
function F.facing(yaw) return (2-math.floor((yaw or 0)/90+.5))&3 end
function F.toggled(meta,yaw)
    meta=meta&7
    if meta&4~=0 then return meta&3 end
    local facing=F.facing(yaw)
    return ((meta&3)==(facing~2) and facing or meta)|4
end
function F.toggle(set,x,y,z,yaw)
    local id=W.get(x,y,z)
    if not F.isGate(id) then return false end
    local old=W.meta(x,y,z)
    local new=F.toggled(old,yaw)
    if not set(x,y,z,id,new) then return false end
    require("sounds").play3d("assets/sounds/block/fence_gate/"..(new&4~=0 and "open" or "close")..math.random(2)..".ogg",
        Vec3(x+.5,y+.5,z+.5),1,.9+math.random()*.1,"block")
    return true
end
return F

