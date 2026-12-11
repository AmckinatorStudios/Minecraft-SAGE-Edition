-- Geometry is a union of eighths of a cell. The same occupancy serves meshes,
-- selection and compound collision. Only orientation is saved, not the corner.
local B = require "blocks"
local S = {}
local dir = {{1,0},{-1,0},{0,1},{0,-1}}
local side = {0xAA,0x55,0xCC,0x33}
local function bit(x,y,z) return 1 << (x + 2*z + 4*y) end
S.dir, S.bit, S.FULL = dir, bit, 255

function S.mask(id, meta, x,y,z, get, getMeta)
    local d = B.byId[id]
    if not d or not d.shape then return B.opaque[id] and 255 or 0 end
    meta = meta or 0
    if d.shape=="mixed" then return 255 end
    if d.shape == "slab" then
        if meta & 8 ~= 0 then return 255 end
        return meta & 1 == 0 and 15 or 240
    elseif d.shape == "vertical" then
        if meta & 8 ~= 0 then return 255 end
        return side[(meta & 3)+1]
    end
    local f = (meta & 3)+1
    local high = side[f]
    if x and get then
        local dx,dz = dir[f][1],dir[f][2]
        local function neighbor(xx,zz)
            local nd=B.byId[get(xx,y,zz)]
            if nd and nd.shape == "stairs" then return getMeta(xx,y,zz) & 7 end
        end
        local function angled(m) return m and (m & 4) == (meta & 4) and ((m & 3) // 2) ~= ((meta & 3) // 2) end
        local a=neighbor(x+dx,z+dz)
        if angled(a) then
            local g=dir[(a & 3)+1]
            if neighbor(x-g[1],z-g[2]) ~= (meta & 7) then
                return (meta & 4 == 0 and 15 or 240) | ((meta & 4 == 0 and 240 or 15) & high & side[(a & 3)+1])
            end
        end
        a=neighbor(x-dx,z-dz)
        if angled(a) then
            local g=dir[(a & 3)+1]
            if neighbor(x+g[1],z+g[2]) ~= (meta & 7) then high=high | side[(a & 3)+1] end
        end
    end
    return (meta & 4 == 0 and 15 or 240) | ((meta & 4 == 0 and 240 or 15) & high)
end

local boxes, edges = {}, {}
function S.boxes(mask)
    if boxes[mask] then return boxes[mask] end
    local remaining, out = mask, {}
    for y=0,1 do for z=0,1 do for x=0,1 do
        if remaining & bit(x,y,z) ~= 0 then
            local bx,by,bz=x,y,z
            local function present(a,b,c)
                for yy=y,b do for zz=z,c do for xx=x,a do
                    if remaining & bit(xx,yy,zz) == 0 then return false end
                end end end
                return true
            end
            if x==0 and present(1,by,bz) then bx=1 end
            if z==0 and present(bx,by,1) then bz=1 end
            if y==0 and present(bx,1,bz) then by=1 end
            out[#out+1]={x/2,y/2,z/2,(bx+1)/2,(by+1)/2,(bz+1)/2}
            for yy=y,by do for zz=z,bz do for xx=x,bx do
                remaining=remaining & ~bit(xx,yy,zz)
            end end end
        end
    end end end
    boxes[mask]=out
    return out
end

-- Boundary edges of the union: a cross-section with one or three filled
-- quadrants turns a corner; two adjacent quadrants form a flat surface.
function S.edges(mask)
    if edges[mask] then return edges[mask] end
    local out={}
    for axis=1,3 do
        local u=axis%3+1
        local v=u%3+1
        for i=0,1 do for j=0,2 do for k=0,2 do
            local p={0,0,0}; p[axis]=i
            local fill=0
            for a=0,1 do for b=0,1 do
                p[u],p[v]=j+a-1,k+b-1
                if p[u]>=0 and p[u]<2 and p[v]>=0 and p[v]<2 and mask & bit(p[1],p[2],p[3])~=0 then
                    fill=fill | (1<<(a+2*b))
                end
            end end
            if fill==6 or fill==9 or fill~=0 and fill~=15 and fill~=3 and fill~=5 and fill~=10 and fill~=12 then
                p[u],p[v]=j,k
                local q={p[1]/2,p[2]/2,p[3]/2,p[1]/2,p[2]/2,p[3]/2}
                q[axis+3]=q[axis+3]+0.5
                out[#out+1]=q
            end
        end end end
    end
    edges[mask]=out
    return out
end

function S.placeMeta(d, nx,ny,nz, x,y,z, yaw)
    local upper=ny<0 or (ny==0 and y>0.5)
    if d.shape=="slab" then return upper and 1 or 0 end
    if d.shape=="vertical" then
        if nx~=0 then return nx>0 and 1 or 0 end
        if nz~=0 then return nz>0 and 3 or 2 end
        -- On a floor/ceiling, looking along an axis keeps that axis stable.
        -- Use the real hit on either side of the center seam. A numerical tie chooses the near half.
        local toward = ({3,1,2,0})[(math.floor((yaw or 0)/90+0.5)&3)+1]
        local u = toward < 2 and x or z
        if math.abs(u-.5)<1e-7 then return toward ~ 1 end
        return (toward & 2) | (u >= .5 and 0 or 1)
    end
    local facing=({3,1,2,0})[(math.floor((yaw or 0)/90+0.5)&3)+1]
    return facing | (upper and 4 or 0)
end

function S.merges(d, oldMeta, nx,ny,nz)
    if oldMeta&8~=0 then return false end
    if d.shape=="slab" then return ny==(oldMeta&1==0 and 1 or -1) end
    if d.shape=="vertical" then
        local f=dir[(oldMeta&3)+1]
        return nx==-f[1] and nz==-f[2] and ny==0
    end
    return false
end

-- Horizontal metadata 0/1, vertical metadata 2..5. Same-material doubles
-- keep the original ID and metadata, so existing worlds need no conversion.
function S.combine(first, oldMeta, second)
    local a,b=B.byId[first],B.byId[second]
    if not a or not b or (a.shape~="vertical" and a.shape~="slab")
        or a.shape~=b.shape or oldMeta&8~=0 then return end
    if first==second then
        return first,8 | (a.shape=="vertical" and a.logSlab and (oldMeta&2) or 0)
    end
    local vertical = a.shape=="vertical"
    local id=B.mixedId(first-(vertical and 1 or 0),second-(vertical and 1 or 0))
    if id then return id,vertical and (oldMeta&3)+2 or oldMeta&1 end
end
function S.materials(id,meta)
    local pair=B.mixed[id]
    if not pair then return end
    local firstMask=meta<2 and (meta==0 and 15 or 240) or side[meta-1] or 15
    local variant=meta<2 and 0 or 1
    return pair[1]+variant,pair[2]+variant,firstMask
end
function S.materialAt(id, meta, x,y,z)
    local a,b,mask=S.materials(id,meta)
    if not a then return id end
    return mask & bit(x>=0.5 and 1 or 0,y>=0.5 and 1 or 0,z>=0.5 and 1 or 0) ~= 0 and a or b
end

function S.verticalPlacement(d,t,x,y,z,yaw)
    local prev=B.byId[t.id]
    if prev and prev.shape=="vertical" and ((t.meta or 0)&8)==0 then
        local meta=(t.meta or 0)&3
        local f=dir[meta+1]
        if t.nx*f[1]+t.nz*f[2]==0 then return meta end
    end
    return S.placeMeta(d,t.nx,t.ny,t.nz,x,y,z,yaw)
end

function S.itemMask(d)
    if d.shape=="stairs" then return S.mask(d.id,1) end
    return S.mask(d.id,0)
end
return S
