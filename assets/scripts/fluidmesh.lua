-- Raw voxel adapters keep the fluid surface identical in meshing and physics.
local W, B = require "world", require "blocks"
local F = {ID = 11}
local ID, ID_MASK, META = F.ID, W.ID_MASK, W.META_SHIFT
local solid = B.solid
local ICE,GLASS=B.byName.ice.id,B.byName.glass.id
local floor, sqrt = math.floor, math.sqrt
local DX, DZ = {-1,1,0,0}, {0,0,-1,1}

local function water(v) return v ~= nil and v & ID_MASK == ID end
local function level(v)
    local n = v >> META & 15
    return n >= 8 and 0 or n
end

-- Base corner is (x,z); the touching cells are [x-1,x] x [z-1,z].
function F.corner(raw,x,y,z)
    local sum, weight = 0, 0
    for dz=-1,0 do
        for dx=-1,0 do
            local xx,zz=x+dx,z+dz
            if water(raw(xx,y+1,zz)) then return 1 end
            local v=raw(xx,y,zz) or 0
            if water(v) then
                local n=v >> META & 15
                local w=(n==0 or n>=8) and 11 or 1
                sum,weight=sum+(level(v)+1)*w,weight+w
            elseif not solid[v & ID_MASK] then
                sum,weight=sum+9,weight+1
            end
        end
    end
    return weight > 0 and 1-sum/(9*weight) or 0
end

function F.surface(raw,x,y,z)
    local gx,gz=floor(x),floor(z)
    if not water(raw(gx,y,gz)) then return 0 end
    if water(raw(gx,y+1,gz)) then return 1 end
    local u,v=x-gx,z-gz
    local a,c=F.corner(raw,gx,y,gz),F.corner(raw,gx+1,y,gz+1)
    if v>=u then
        local b=F.corner(raw,gx,y,gz+1)
        return a*(1-v)+b*(v-u)+c*u
    end
    local d=F.corner(raw,gx+1,y,gz)
    return a*(1-u)+d*(u-v)+c*v
end

-- Level slope, edge spill, and the vertical pull of a falling column at walls.
function F.flow(raw,x,y,z)
    local v=raw(x,y,z)
    if not water(v) then return 0,0,0 end
    local here=level(v)
    local fx,fz,wall=0,0,false
    local falling = (v >> META & 15) >= 8
    for i=1,4 do
        local xx,zz=x+DX[i],z+DZ[i]
        local side=raw(xx,y,zz)
        local sid=(side or 0)&ID_MASK
        local diff=0
        if water(side) then
            diff=level(side)-here
        elseif not solid[sid] then
            local under=raw(xx,y-1,zz)
            if water(under) then diff=level(under)-here+8 end
        end
        fx,fz=fx+DX[i]*diff,fz+DZ[i]*diff
        if falling and (solid[sid] or solid[(raw(xx,y+1,zz) or 0)&ID_MASK]) then wall=true end
    end
    local m=sqrt(fx*fx+fz*fz)
    if wall then
        if m<1e-10 then return 0,-1,0 end
        local scale=sqrt(37)
        return fx/m/scale,-6/scale,fz/m/scale
    end
    if m<1e-10 then return 0,0,0 end
    return fx/m,0,fz/m
end


local SKY, BLK=W.SKY_SHIFT,W.BLK_SHIFT
local opaque=B.opaque
local FACES={
    {{0,1,0},{0,1,1},{1,1,1},{1,1,0}},
    {{0,0,0},{1,0,0},{1,0,1},{0,0,1}},
    {{1,0,0},{1,1,0},{1,1,1},{1,0,1}},
    {{0,0,0},{0,0,1},{0,1,1},{0,1,0}},
    {{0,0,1},{1,0,1},{1,1,1},{0,1,1}},
    {{0,0,0},{0,1,0},{1,1,0},{1,0,0}},
}
local NORMAL={{0,1,0},{0,-1,0},{1,0,0},{-1,0,0},{0,0,1},{0,0,-1}}
local max=math.max

-- Renders to the existing indexed transparent section batch. UV.x values 4..5
-- select the animated flow strip; UV2.x bit range 16+ selects a biome tint.
-- The same corner/diagonal interpolation is used by surface().
local function quad(b,fi,x,y,z,h0,h1,h2,h3,fx,fz,sky,block,tint)
    local pos,nor,uv,uv2,idx=b.position,b.normal,b.uv,b.uv2,b.index
    local base=b.n
    local nx,ny,nz=table.unpack(NORMAL[fi])
    local flowTop=fi==1 and (fx~=0 or fz~=0)
    local ca,sa
    if flowTop then
        -- atan2(fz,fx)-PI/2, using the already unit-length XZ vector.
        local rot=math.atan(fz,fx)-math.pi/2
        ca,sa=math.cos(rot),math.sin(rot)
    end
    local mode=(fi>2 or flowTop) and 4 or 0
    for k,p in ipairs(FACES[fi]) do
        local qx,qy,qz=p[1],p[2],p[3]
        local h=qx==0 and (qz==0 and h0 or h1) or (qz==0 and h3 or h2)
        local j=(base+k-1)*3
        pos[j+1],pos[j+2],pos[j+3]=x+qx,y+qy*h,z+qz
        nor[j+1],nor[j+2],nor[j+3]=nx,ny,nz
        local u,v
        if flowTop then
            local a,d=(qx-.5)*.5,(qz-.5)*.5
            u,v=.5+a*ca+d*sa,.5+a*sa-d*ca
        elseif fi<=2 then
            u,v=qx,1-qz
        else
            u=(nx~=0 and qz or qx)*.5
            v=(1+qy*h)*.5
        end
        local i=(base+k-1)*2
        uv[i+1],uv[i+2]=u+mode,v
        uv2[i+1],uv2[i+2]=sky+16*tint,block
    end
    local n=#idx
    idx[n+1],idx[n+2],idx[n+3],idx[n+4],idx[n+5],idx[n+6]=base+1,base+2,base+3,base+1,base+3,base+4
    b.n=base+4
end

local function face(v)
    local id=(v or 0) & ID_MASK
    -- Ice and full glass have just one interface with the water. The material
    -- on the solid side draws it rather than two almost coincident alpha layers.
    return id~=ID and not opaque[id] and id~=ICE and id~=GLASS
end
local function light(own,other)
    other=other or 0
    return max(own>>SKY&15,other>>SKY&15),max(own>>BLK&15,other>>BLK&15)
end

function F.emit(b,raw,corner,x,y,z,biome,v,top,down,east,west,south,north)
    -- Section meshing already has the padded voxel window and its strides;
    -- isolated callers can instead supply just the raw callback.
    if v==nil then
        v=raw(x,y,z)
        top,down=raw(x,y+1,z),raw(x,y-1,z)
        east,west=raw(x+1,y,z),raw(x-1,y,z)
        south,north=raw(x,y,z+1),raw(x,y,z-1)
    end
    -- An opaque non-liquid ceiling can also close the top. Still compute
    -- exposed side heights in this case, including a waterfall's full height.
    local up,dn,ee,ww,ss,nn=face(top),face(down),face(east),face(west),face(south),face(north)
    if not (up or dn or ee or ww or ss or nn) then return end
    local a,c,d,e=0,0,0,0
    if up or ee or ww or ss or nn then
        if water(top) then a,c,d,e=1,1,1,1
        else a,c,d,e=corner(x,y,z),corner(x,y,z+1),corner(x+1,y,z+1),corner(x+1,y,z) end
    end
    local tint=biome(x,z)
    local function emit(fi,neighbor,fx,fz)
        local sky,block=light(v,neighbor)
        quad(b,fi,x,y,z,a,c,d,e,fx or 0,fz or 0,sky,block,tint)
    end
    if up then
        local fx,_,fz=F.flow(raw,x,y,z)
        emit(1,top,fx,fz)
    end
    if dn then emit(2,down) end
    if ee then emit(3,east) end
    if ww then emit(4,west) end
    if ss then emit(5,south) end
    if nn then emit(6,north) end
end

return F
