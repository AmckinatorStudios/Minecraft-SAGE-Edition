-- World decoration for generator v3. All coordinates are world coordinates;
-- the target gets only clipped writes from stable origin-chunk plans.
local B = require "blocks"
local Random = require "genrandom"
local Trees = require "trees"
local Noise = require "gennoise"
local flowerBank = Noise.new(Random.new(2345),1)

local D = {}
-- A constant neighbor callback identifies one generator/biome preset. Each
-- worker has its own Lua state and therefore its own bounded cache.
local lakesByWorld=setmetatable({}, {__mode="k"})
local function worldCache(seed,neighbor)
    local v=lakesByWorld[neighbor]
    if not v or v.seed~=seed then
        v={seed=seed,items={},order={},next=0}
        lakesByWorld[neighbor]=v
    end
    return v
end
local U = {
    air=0, stone=1, grass=2, dirt=3, sand=8, gravel=9, water=11,
    ice=29, clay=30, tall=22, poppy=23, dandelion=24, cactus=41,
    snow=77, dead=212, brown=213, red=214, double=215,
}
local SEA, TOP = 63, 256
local sqrt, floor, max, min, abs = math.sqrt, math.floor, math.max, math.min, math.abs

-- Vanilla population seeding starts from two nextLong-derived odd multipliers.
-- Java signed division truncates toward zero (Lua integer // does not).
local function odd(x)
    return ((x < 0 and (x + (x & 1)) or x) // 2) * 2 + 1
end
function D.salts(seed)
    local r=Random.new(seed)
    return odd(r:nextLong()),odd(r:nextLong())
end
local function coords(r, cx, cz)
    return cx*16+8+r:nextInt(16),cz*16+8+r:nextInt(16)
end
local function inRegion(x,z,bx,bz)
    return x>=bx and x<bx+16 and z>=bz and z<bz+16
end
local function uindex(x,y,z)
    return (z*16+x)*8+y
end
local function lakeCell(plan,x,y,z)
    local a,b,c=x-plan.x,y-plan.y,z-plan.z
    return a>=0 and a<16 and b>=0 and b<8 and c>=0 and c<16 and plan.mask[uindex(a,b,c)]==true
end
local function edge(m,x,y,z)
    return x>0 and m[uindex(x-1,y,z)] or x<15 and m[uindex(x+1,y,z)]
        or y>0 and m[uindex(x,y-1,z)] or y<7 and m[uindex(x,y+1,z)]
        or z>0 and m[uindex(x,y,z-1)] or z<15 and m[uindex(x,y,z+1)]
end
local function lakePlan(x,y,z,r,height,biome)
    if biome(x,z)=="desert" then return end
    y=min(y,max(height(x,z),SEA-1))-4
    if y<=0 then return end
    x,z=x-8,z-8
    local m={}
    local bubbles=r:nextInt(4)+4
    for _=1,bubbles do
        local w,h,d=r:nextDouble()*6+3,r:nextDouble()*4+2,r:nextDouble()*6+3
        local cx,cy,cz=r:nextDouble()*(16-w-2)+1+w/2,r:nextDouble()*(8-h-4)+2+h/2,r:nextDouble()*(16-d-2)+1+d/2
        for xx=1,14 do
            local qx=((xx-cx)/(w/2))^2
            if qx<1 then
                for zz=1,14 do
                    local xz=qx+((zz-cz)/(d/2))^2
                    if xz<1 then
                        for yy=1,6 do
                            if xz+((yy-cy)/(h/2))^2<1 then m[uindex(xx,yy,zz)]=true end
                        end
                    end
                end
            end
        end
    end
    -- Validate the entire boundary against shared, undecorated terrain,
    -- not against whichever neighbor happens to have finished generation.
    -- This also prevents the lake stage from piercing natural seas/rivers.
    for zz=0,15 do
        for xx=0,15 do
            local surface
            for yy=0,7 do
                if not m[uindex(xx,yy,zz)] and edge(m,xx,yy,zz) then
                    surface=surface or height(x+xx,z+zz)
                    local solid=y+yy<=surface
                    local water=not solid and y+yy<SEA
                    if yy>=4 and water or yy<4 and not (solid or water) then return end
                end
            end
        end
    end
    return {x=x,y=y,z=z,mask=m}
end

function D.apply(seed,ctx)
    local modern=ctx.vegetationVersion==1
    local cx,cz=ctx.cx,ctx.cz
    local bx,bz=cx*16,cz*16
    local biome=ctx.biome
    local get,set=ctx.get,ctx.set
    local cache={}
    local function key(x,z) return (x-bx+128)*256+(z-bz+128) end
    local function terrain(x,z)
        local k=key(x,z)
        local v=cache[k]
        if v==nil then v=ctx.neighbor(x,z) or 0;cache[k]=v end
        return v
    end
    local a,b=D.salts(seed)
    local function rng(x,z,salt)
        return Random.new(((x*a+z*b) ~ seed) ~ salt)
    end
    local lakes,world={},worldCache(seed,ctx.neighbor)
    -- Check a cheap candidate rectangle before any call into density. Its
    -- 16-cell box must overlap the target or the clearance of a clipped tree.
    for ox=cx-2,cx+1 do
        for oz=cz-2,cz+1 do
            local k=ox..":"..oz
            local p=world.items[k]
            if p==nil then
                local r=rng(ox,oz,0)
                if r:nextInt(4)==0 then
                    local x,z=coords(r,ox,oz)
                    local y=r:nextInt(TOP)
                    if x+7>=bx-16 and x-8<=bx+31 and z+7>=bz-16 and z-8<=bz+31 then
                        p=lakePlan(x,y,z,r,terrain,biome) or false
                    end
                else p=false end
                if p~=nil then
                    world.next=world.next%96+1
                    local old=world.order[world.next]
                    if old then world.items[old]=nil end
                    world.order[world.next],world.items[k]=k,p
                end
            end
            if p and p.x+15>=bx-16 and p.x<=bx+31 and p.z+15>=bz-16 and p.z<=bz+31 then
                lakes[#lakes+1]=p
            end
        end
    end
    for _,p in ipairs(lakes) do
        local x0,x1=max(bx,p.x),min(bx+15,p.x+15)
        local z0,z1=max(bz,p.z),min(bz+15,p.z+15)
        if x0<=x1 and z0<=z1 then
            for z=z0,z1 do
                for x=x0,x1 do
                    local highest
                    for yy=0,7 do
                        local y=p.y+yy
                        local xx,zz=x-p.x,z-p.z
                        local m=p.mask
                        if m[uindex(xx,yy,zz)] then
                            set(x,y,z,yy<4 and U.water or U.air,0)
                            highest=yy
                        elseif yy<4 and edge(m,xx,yy,zz) and get(x,y,z)==U.air then
                            -- Existing caves may intersect the shell. Seal only
                            -- this sampled boundary cell to avoid bottom leaks.
                            set(x,y,z,U.stone,0)
                        end
                    end
                    if highest and highest>=4 then
                        local floorY=p.y+highest-1
                        if floorY>=SEA-2 and get(x,floorY,z)==U.dirt then
                            set(x,floorY,z,biome(x,z)=="desert" and U.sand or U.grass,0)
                        end
                    end
                end
            end
        end
    end

    local function virtual(x,y,z)
        for _,p in ipairs(lakes) do
            if lakeCell(p,x,y,z) then return y>=p.y+4 and U.air or U.water end
        end
        local h=terrain(x,z)
        if y>h then return y<SEA and U.water or U.air end
        local desert=biome(x,z)=="desert"
        if y==h and y>=SEA-1 then return desert and U.sand or U.grass end
        return h-y<3 and not desert and U.dirt or U.stone
    end
    local function dry(x,z)
        local y=terrain(x,z)+1
        local valid=y>=SEA and virtual(x,y-1,z)==U.grass and virtual(x,y,z)==U.air
        if valid and modern and ctx.treeGround then valid=ctx.treeGround(x,y-1,z) end
        return valid,y
    end
    local function ownerBiome(x,z)
        return biome(x*16+16,z*16+16)
    end

    -- Choose each site from its owner chunk. Decide collisions in owner space,
    -- and let the existing oak/big oak/birch/Taiga2 generators check clearance.
    local planned={}
    local function treeCandidates(ox,oz)
        local k=key(ox*16,oz*16)
        if planned[k] then return planned[k] end
        local r=rng(ox,oz,0x54524545)
        local owner=ownerBiome(ox,oz)
        local count=owner=="forest" and 10 or owner=="plains" and 0 or owner=="snow" and 0 or 0
        if modern then
            if (owner=="forest" or owner=="snow") and r:nextInt(10)==0 then count=count+1 end
        elseif owner~="desert" and r:nextInt(owner=="snow" and 5 or 10)==0 then count=count+1 end
        local out={}
        for i=1,count do
            local x,z=coords(r,ox,oz)
            local s=r:nextLong()
            local localBiome=biome(x,z)
            local kind,reach
            if modern then
                if owner=="snow" then
                    if localBiome=="snow" then kind,reach="spruce",3 end
                elseif owner=="forest" then
                    local pick=r:nextInt(100)
                    if localBiome=="forest" then
                        if pick<72 then kind,reach="oak",2
                        elseif pick<92 then kind,reach="birch",2
                        else kind,reach="bigOak",8 end
                    end
                end
            elseif localBiome~="desert" then
                kind=localBiome=="snow" and "spruce" or localBiome=="forest" and r:nextInt(5)==0 and "birch" or "oak"
                reach=kind=="birch" and 2 or kind=="spruce" and 3 or
                    Random.new(s):nextInt(10)==0 and 8 or 2
            end
            if kind then
                out[#out+1]={x=x,z=z,seed=s,kind=kind,ox=ox,oz=oz,i=i,reach=reach}
            end
        end
        planned[k]=out
        return out
    end
    local function treeSite(t)
        -- Neighbor origin lists contain many positions that can never touch
        -- this target. Resolve their (costly) terrain only when relevant.
        if t.good==nil then t.good,t.y=dry(t.x,t.z) end
        return t.good
    end
    local function retained(t)
        for ox=t.ox-1,t.ox+1 do
            for oz=t.oz-1,t.oz+1 do
                for _,n in ipairs(treeCandidates(ox,oz)) do
                    if abs(n.x-t.x)<=2 and abs(n.z-t.z)<=2 and
                        (n.ox<t.ox or n.ox==t.ox and (n.oz<t.oz or n.oz==t.oz and n.i<t.i)) and treeSite(n) then
                        return false
                    end
                end
            end
        end
        return true
    end
    local crowns={}
    local function writeTree(x,y,z,id,meta)
        if y<0 or y>=TOP or not inRegion(x,z,bx,bz) then return end
        local old=get(x,y,z)
        if id==U.dirt then
            if old==U.grass or old==U.dirt then set(x,y,z,id,meta or 0) end
        elseif old==U.air or B.isLeaves[old] then
            set(x,y,z,id,meta or 0)
            local k=key(x,z)
            crowns[k]=max(crowns[k] or 0,y)
        end
    end
    local countTrees=0
    for ox=cx-1,cx do
        for oz=cz-1,cz do
            for _,t in ipairs(treeCandidates(ox,oz)) do
                local n=t.reach
                if t.x>=bx-n and t.x<=bx+15+n and t.z>=bz-n and t.z<=bz+15+n and treeSite(t) and retained(t) then
                    local r=Random.new(t.seed)
                    local grew
                    if modern then grew=Trees.generate(t.kind,r,t.x,t.y,t.z,virtual,writeTree)
                    else grew=Trees.grow(t.kind,r,t.x,t.y,t.z,false,virtual,writeTree) end
                    if grew and inRegion(t.x,t.z,bx,bz) then countTrees=countTrees+1 end
                end
            end
        end
    end

    -- BiomeDecorator shore material disks. Try offsets around sources, never
    -- replace bedrock/ore/structures and never enqueue generated water.
    local function shore(ox,oz)
        local r=rng(ox,oz,0x53484f52)
        for i=1,7 do
            local x,z=coords(r,ox,oz)
            local id=i<=3 and U.sand or i<=5 and U.gravel or U.clay
            local range=r:nextInt(id==U.clay and 2 or 4)+2
            if x+range>=bx and x-range<bx+16 and z+range>=bz and z-range<bz+16 then
                local y=terrain(x,z)
                if virtual(x,y+1,z)~=U.water then goto nextDisk end
                for xx=max(x-range,bx),min(x+range,bx+15) do
                    for zz=max(z-range,bz),min(z+range,bz+15) do
                        if (xx-x)^2+(zz-z)^2<=range*range then
                            for dy=-1,1 do
                                local ny=y+dy
                                local old=get(xx,ny,zz)
                                if old==U.dirt or old==U.grass or old==U.sand then set(xx,ny,zz,id,0) end
                            end
                        end
                    end
                end
            end
            ::nextDisk::
        end
    end

    local function decorateV4(ox,oz,owner)
        local population=rng(ox,oz,0x464c4f57)
        local grassCount,flowerCount,doubleCount=2,2,0
        if owner=="plains" then
            grassCount,flowerCount,doubleCount=10,4,7
            if Noise.simplexPoint(flowerBank,(ox*16+8)/200,(oz*16+8)/200)<-.8 then
                grassCount,flowerCount,doubleCount=5,15,0
            end
        elseif owner=="snow" then grassCount=1 end

        local function patch(id,attempts)
            local r=Random.new(population:nextLong())
            local x,z=coords(r,ox,oz)
            if x<bx-7 or x>bx+22 or z<bz-7 or z>bz+22 then return end
            local surface=math.max(1,terrain(x,z)+1)
            local y
            if id==U.tall then
                y=r:nextInt(2*surface)
                -- Search starts from a random elevation, skips air (and
                -- foliage, which is absent from immutable pre-tree data).
                -- Bounds on sea and lake lids avoid dozens of guaranteed-air
                -- queries without changing the reached column.
                local high=math.max(surface-1,SEA-1)
                for _,p in ipairs(lakes) do
                    if x>=p.x and x<p.x+16 and z>=p.z and z<p.z+16 then high=max(high,p.y+3) end
                end
                y=min(y,high)
                while y>0 and virtual(x,y,z)==U.air do y=y-1 end
            else
                y=r:nextInt(surface+32)
                if id==nil then id=r:nextInt(3)==0 and U.dandelion or U.poppy end
            end
            for _=1,attempts do
                local xx=x+r:nextInt(8)-r:nextInt(8)
                local yy=y+r:nextInt(4)-r:nextInt(4)
                local zz=z+r:nextInt(8)-r:nextInt(8)
                if yy>0 and yy<TOP and inRegion(xx,zz,bx,bz) and get(xx,yy,zz)==U.air then
                    local soil=get(xx,yy-1,zz)
                    if (soil==U.grass or soil==U.dirt) and biome(xx,zz)==owner then
                        if id~=U.double then
                            set(xx,yy,zz,id,0)
                        elseif yy+1<TOP and get(xx,yy+1,zz)==U.air then
                            -- Identical X/Z means both halves belong to this
                            -- job even when they straddle vertical sections.
                            set(xx,yy,zz,id,0)
                            set(xx,yy+1,zz,id,8)
                        end
                    end
                end
            end
        end
        for _=1,doubleCount do patch(U.double,64) end
        for _=1,flowerCount do patch(nil,64) end
        for _=1,grassCount do patch(U.tall,128) end
    end

    local function decorate(ox,oz)
        local population=rng(ox,oz,0x464c4f57)
        local owner=ownerBiome(ox,oz)
        if modern and owner~="desert" then return decorateV4(ox,oz,owner) end
        local function patch(id,attempts,hspan)
            local r=Random.new(population:nextLong())
            local x,z=coords(r,ox,oz)
            if x<bx-7 or x>bx+22 or z<bz-7 or z>bz+22 then return end
            local _,y=dry(x,z)
            for _=1,attempts do
                local xx=x+r:nextInt(8)-r:nextInt(8)
                local yy=y+r:nextInt(hspan)-r:nextInt(hspan)
                local zz=z+r:nextInt(8)-r:nextInt(8)
                local len=id==U.cactus and r:nextInt(r:nextInt(3)+1)+1
                if yy>0 and yy<TOP and inRegion(xx,zz,bx,bz) and get(xx,yy,zz)==U.air then
                    local h=get(xx,yy-1,zz)
                    if id==U.cactus then
                        -- Cacti never share a four-way face, including across
                        -- a seam; parity only affects the eligible candidates.
                        if h==U.sand and ((xx+zz)&1)==0 and biome(xx,zz)=="desert" and virtual(xx+1,yy,zz)==U.air and virtual(xx-1,yy,zz)==U.air
                            and virtual(xx,yy,zz+1)==U.air and virtual(xx,yy,zz-1)==U.air then
                            for j=0,len-1 do
                                if yy+j>=TOP or get(xx,yy+j,zz)~=U.air or virtual(xx+1,yy+j,zz)~=U.air
                                    or virtual(xx-1,yy+j,zz)~=U.air or virtual(xx,yy+j,zz+1)~=U.air
                                    or virtual(xx,yy+j,zz-1)~=U.air then break end
                                set(xx,yy+j,zz,id,0)
                            end
                        end
                    elseif id==U.dead then
                        if h==U.sand and biome(xx,zz)=="desert" then set(xx,yy,zz,id,0) end
                    else
                        local b=biome(xx,zz)
                        if (h==U.grass or h==U.dirt) and (b=="forest" or b=="plains") then
                            local mushroom=id==U.brown or id==U.red
                            if not mushroom or crowns[key(xx,zz)] and crowns[key(xx,zz)]>yy then set(xx,yy,zz,id,0) end
                        end
                    end
                end
            end
        end
        if owner=="desert" then
            for _=1,10 do patch(U.cactus,10,4) end
            for _=1,2 do patch(U.dead,4,4) end
        elseif owner=="plains" or owner=="forest" then
            local plains=owner=="plains"
            local flowerCount,grassCount=plains and 4 or 2,plains and 10 or 2
            local pollen=plains and Noise.simplexPoint(flowerBank,(ox*16+8)/200,(oz*16+8)/200)
            if pollen and pollen<-.8 then
                flowerCount,grassCount=15,5
            end
            for i=1,flowerCount do patch(i%2==0 and U.poppy or U.dandelion,64,4) end
            for _=1,grassCount do patch(U.tall,128,4) end
            if owner=="forest" then
                if population:nextInt(4)==0 then patch(U.brown,16,4) end
                if population:nextInt(8)==0 then patch(U.red,16,4) end
            end
        end
    end
    -- +8 vanilla population offset plus +/-7 scattering fits these two owners.
    for ox=cx-1,cx do
        for oz=cz-1,cz do shore(ox,oz);decorate(ox,oz) end
    end

    -- Use metadata 0, not WinterGround's seasonal marker. Freeze just the
    -- exposed top source, never every block in a water column.
    local snow,ice=0,0
    for z=bz,bz+15 do
        for x=bx,bx+15 do
            if biome(x,z)=="snow" then
                for y=min(TOP-2,max(SEA-1,terrain(x,z),crowns[key(x,z)] or 0)),1,-1 do
                    local id=get(x,y,z)
                    if id~=U.air and id~=U.tall and id~=U.poppy and id~=U.dandelion then
                        if id==U.water and get(x,y+1,z)==U.air then
                            set(x,y,z,U.ice,0);ice=ice+1
                        elseif id~=U.ice and id~=U.snow and (B.isLeaves[id] or B.opaque[id] and B.solid[id]) then
                            local above=get(x,y+1,z)
                            if above==U.air or not modern and (above==U.tall or above==U.poppy or above==U.dandelion) then
                                set(x,y+1,z,U.snow,0);snow=snow+1
                            end
                        end
                        break
                    end
                end
            end
        end
    end
    local lakeCount=0
    for _,p in ipairs(lakes) do
        if p.x<=bx+15 and p.z<=bz+15 and p.x+15>=bx and p.z+15>=bz then lakeCount=lakeCount+1 end
    end
    return {trees=countTrees,lakes=lakeCount,snow=snow,ice=ice}
end

return D

