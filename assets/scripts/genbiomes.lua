-- Layered Java-era biome generator, cropped to the four game biomes.
-- Climate/ocean markers are private intermediates, never emitted as biome IDs.
local M = {}
local floor, min = math.floor, math.min
local A, B = 6364136223846793005, 1442695040888963407
local MASK32 = 0xffffffff
local SIG40 = 0x10000000000
local CACHE_LIMIT = 8192

M.climate = {
    plains = {id=1, baseHeight=.125, variation=.05, temperature=.8, rainfall=.4, grassRGB=0x91bd59, foliageRGB=0x77ab2f},
    forest = {id=4, baseHeight=.1, variation=.2, temperature=.7, rainfall=.8, grassRGB=0x79c05a, foliageRGB=0x59ae30},
    desert = {id=2, baseHeight=.125, variation=.05, temperature=2, rainfall=0, grassRGB=0xbfb755, foliageRGB=0xaea42a},
    snow = {id=12, baseHeight=.125, variation=.05, temperature=0, rainfall=.5, grassRGB=0x80b497, foliageRGB=0x60a17b},
}
local names = {[1]="plains",[2]="desert",[4]="forest",[12]="snow"}
local function mix(s,k) return s*(s*A+B)+k end -- 64-bit Java wrapping via Lua integer arithmetic
local function layerSeed(s)
    return mix(mix(mix(s,s),s),s)
end
local function worldSeed(s,k)
    local b=layerSeed(k)
    return mix(mix(mix(s,b),b),b)
end
local function cell(s,x,z) return mix(mix(mix(mix(s,x),z),x),z) end
local function pick(s,n)
    -- Java's signed >>24 (Lua's bit shift is unsigned).
    local a=s>>24
    if s<0 then a=a-SIG40 end
    return a%n
end
local function nextPick(s,n,w) return pick(s,n),mix(s,w) end
local function key(x,z) return (x<<32) | (z&MASK32) end
local function cache(f)
    local t, count={},0
    return function(x,z)
        local k=key(x,z)
        local hit=t[k]
        if hit~=nil then return hit end
        hit=f(x,z)
        if count>=CACHE_LIMIT then t,count={},0 end
        t[k]=hit
        count=count+1
        return hit
    end
end
local function majority(a,b,c,d,s)
    if b==c and c==d then return b end
    if a==b and a==c or a==b and a==d or a==c and a==d then return a end
    if a==b and c~=d or a==c and b~=d or a==d and b~=c then return a end
    if b==c and a~=d or b==d and a~=c then return b end
    if c==d and a~=b then return c end
    local n=pick(s,4)
    return n==0 and a or n==1 and b or n==2 and c or d
end
local function zoom(seed,salt,parent,fuzzy)
    local w=worldSeed(seed,salt)
    return cache(function(x,z)
        local qx,qz=x//2,z//2
        local rx,rz=x&1,z&1
        local a=parent(qx,qz)
        if rx==0 and rz==0 then return a end
        local s=cell(w,qx*2,qz*2)
        if rx==0 then return pick(s,2)==0 and a or parent(qx,qz+1) end
        s=mix(s,w) -- lower left consumed the first sample in the original tile loop
        local b=parent(qx+1,qz)
        if rz==0 then return pick(s,2)==0 and a or b end
        s=mix(s,w)
        local c,d=parent(qx,qz+1),parent(qx+1,qz+1)
        if not fuzzy then return majority(a,b,c,d,s) end
        local n=pick(s,4)
        return n==0 and a or n==1 and b or n==2 and c or d
    end)
end
local function magnify(seed,salt,p,count)
    for i=0,count-1 do p=zoom(seed,salt+i,p) end
    return p
end
local function addIsland(seed,salt,parent)
    local w=worldSeed(seed,salt)
    return cache(function(x,z)
        local v=parent(x,z)
        local a,b,c,d=parent(x-1,z-1),parent(x+1,z-1),parent(x-1,z+1),parent(x+1,z+1)
        local s=cell(w,x,z)
        if v==0 and (a~=0 or b~=0 or c~=0 or d~=0) then
            local taken,n=1,1
            if a~=0 then if pick(s,n)==0 then taken=a end;n,s=n+1,mix(s,w) end
            if b~=0 then if pick(s,n)==0 then taken=b end;n,s=n+1,mix(s,w) end
            if c~=0 then if pick(s,n)==0 then taken=c end;n,s=n+1,mix(s,w) end
            if d~=0 then if pick(s,n)==0 then taken=d end;s=mix(s,w) end
            if pick(s,3)==0 or taken==4 then return taken end
        elseif v~=0 and (a==0 or b==0 or c==0 or d==0) and pick(s,5)==0 then
            if v==4 then return 4 end
            return 0
        end
        return v
    end)
end
local function oceanIslands(seed,p)
    local w=worldSeed(seed,2)
    return cache(function(x,z)
        local v=p(x,z)
        if v==0 and p(x-1,z)==0 and p(x+1,z)==0 and p(x,z-1)==0 and p(x,z+1)==0 and pick(cell(w,x,z),2)==0 then return 1 end
        return v
    end)
end
local function addSnow(seed,p)
    local w=worldSeed(seed,2)
    return cache(function(x,z)
        if p(x,z)==0 then return 0 end
        local n=pick(cell(w,x,z),6)
        return n==0 and 4 or n==1 and 3 or 1
    end)
end
local function edge(seed,salt,p,mode)
    local w=worldSeed(seed,salt)
    return cache(function(x,z)
        local v=p(x,z)
        if mode=="special" then
            if v~=0 then
                local n,s=nextPick(cell(w,x,z),13,w)
                if n==0 then return v|((pick(s,15)+1)<<8) end
            end
            return v
        end
        if mode=="coolWarm" and v~=1 or mode=="heatIce" and v~=4 then return v end
        local a,b,c,d=p(x-1,z),p(x+1,z),p(x,z-1),p(x,z+1)
        if mode=="coolWarm" then
            if a>=3 or b>=3 or c>=3 or d>=3 then return 2 end
        elseif a==1 or a==2 or b==1 or b==2 or c==1 or c==2 or d==1 or d==2 then
            return 3
        end
        return v
    end)
end
local function islandClimate(seed)
    local w=worldSeed(seed,1)
    local p=cache(function(x,z) return (x==0 and z==0 or pick(cell(w,x,z),10)==0) and 1 or 0 end)
    p=zoom(seed,2000,p,true)
    p=addIsland(seed,1,p)
    p=zoom(seed,2001,p)
    p=addIsland(seed,2,p)
    p=addIsland(seed,50,p)
    p=addIsland(seed,70,p)
    p=oceanIslands(seed,p)
    p=addSnow(seed,p)
    p=addIsland(seed,3,p)
    p=edge(seed,2,p,"coolWarm")
    p=edge(seed,2,p,"heatIce")
    p=edge(seed,3,p,"special")
    p=zoom(seed,2002,p)
    p=zoom(seed,2003,p)
    p=addIsland(seed,4,p)
    -- The mushroom-island and deep-ocean nodes only add excluded biome types.
    -- Preserve their support for the raw river branch without exposing the IDs.
    local parent=p
    local ms=worldSeed(seed,5)
    p=cache(function(x,z)
        local v=parent(x,z)
        if v==0 and parent(x-1,z-1)==0 and parent(x+1,z-1)==0 and parent(x-1,z+1)==0 and parent(x+1,z+1)==0 and pick(cell(ms,x,z),100)==0 then return 14 end
        return v
    end)
    local m=p
    return cache(function(x,z)
        local v=m(x,z)
        if v==0 and m(x-1,z)==0 and m(x+1,z)==0 and m(x,z-1)==0 and m(x,z+1)==0 then return 24 end
        return v
    end)
end
local hot={2,2,2,1,1,1}            -- savannas collapse to plains
local warm={4,4,1,1,4,4}           -- forests, mountains and swamps collapse to permitted neighbours
local cool={4,1,4,1}
local function chooseBiome(seed,p)
    local w=worldSeed(seed,200)
    return cache(function(x,z)
        local raw=p(x,z)
        local v=raw&255
        local s=cell(w,x,z)
        if v==4 then return 12 end
        if v==1 then
            if raw~=v then return 2 end -- mesas collapse to desert
            return hot[1+pick(s,#hot)]
        end
        if v==2 then return warm[1+pick(s,#warm)] end
        if v==3 then return cool[1+pick(s,#cool)] end
        -- No ocean/mushroom output ID is allowed. Retain connected water basins
        -- from terrain density while giving these columns temperate land colour.
        if v==14 then return 4 end
        return pick(s,4)==0 and 4 or 1
    end)
end
local function biomeEdge(p)
    return cache(function(x,z)
        local v=p(x,z)
        if v~=2 then return v end
        -- Use permitted transitional plains in place of the excluded wooded hills.
        if p(x-1,z)==12 or p(x+1,z)==12 or p(x,z-1)==12 or p(x,z+1)==12 then return 1 end
        return v
    end)
end
local function smooth(seed,salt,p)
    local w=worldSeed(seed,salt)
    return cache(function(x,z)
        local a,b,c,d=p(x-1,z),p(x+1,z),p(x,z-1),p(x,z+1)
        if a==b and c==d then return pick(cell(w,x,z),2)==0 and a or c end
        if a==b then return a end
        if c==d then return c end
        return p(x,z)
    end)
end
local function riverInit(seed,p)
    local w=worldSeed(seed,100)
    return cache(function(x,z)
        local v=p(x,z)
        if v==0 then return 0 end
        return pick(cell(w,x,z),299999)+2
    end)
end
local function riverFilter(n) return n>=2 and (2+(n&1)) or n end
local function riverBranch(seed,p)
    p=magnify(seed,1000,p,2)
    p=magnify(seed,1000,p,4)
    local parent=p
    p=cache(function(x,z)
        local a=riverFilter(parent(x,z))
        return (a==riverFilter(parent(x-1,z)) and a==riverFilter(parent(x+1,z)) and
            a==riverFilter(parent(x,z-1)) and a==riverFilter(parent(x,z+1))) and -1 or 7
    end)
    return smooth(seed,1000,p)
end
local function voronoi(seed,parent)
    local w=worldSeed(seed,10)
    local jitter=cache(function(qx,qz)
        local n,s=nextPick(cell(w,qx*4,qz*4),1024,w)
        -- Store both offsets packed, one value per vertex and no tuples.
        return (n<<10)|pick(s,1024)
    end)
    local function d(qx,qz,x,z,ox,oz)
        local j=jitter(qx,qz)
        local dx=(j>>10)*(.003515625)-1.8+ox-x
        local dz=(j&1023)*(.003515625)-1.8+oz-z
        return dx*dx+dz*dz
    end
    return function(x,z)
        x,z=x-2,z-2
        local qx,qz=x//4,z//4
        local a,b=x&3,z&3
        local nw,ne,sw,se=d(qx,qz,a,b,0,0),d(qx+1,qz,a,b,4,0),d(qx,qz+1,a,b,0,4),d(qx+1,qz+1,a,b,4,4)
        if nw<ne and nw<sw and nw<se then return parent(qx,qz) end
        if ne<nw and ne<sw and ne<se then return parent(qx+1,qz) end
        if sw<nw and sw<ne and sw<se then return parent(qx,qz+1) end
        return parent(qx+1,qz+1)
    end
end
function M.new(seed,forced)
    assert(math.type(seed)=="integer","64-bit biome seed must be a Lua integer")
    assert(forced==nil or M.climate[forced],"unknown forced biome")
    if forced then
        local same=function() return forced end
        return {quart=same,block=same,river=function() return false end}
    end
    local climate=islandClimate(seed)
    local init=riverInit(seed,climate)
    local rivers=riverBranch(seed,init)
    local biomes=biomeEdge(magnify(seed,1000,chooseBiome(seed,climate),2))
    -- Hills, rare biome and shore do not expose additional IDs in this game.
    -- AddIsland at the first biome-size zoom is a no-op now every ID is land.
    biomes=smooth(seed,1000,magnify(seed,1000,biomes,4))
    local blocks=voronoi(seed,biomes)
    local function toName(x,z) return names[biomes(x,z)] end
    local function atBlock(x,z) return names[blocks(x,z)] end
    return {quart=toName,block=atBlock,river=function(x,z) return rivers(x,z)==7 end}
end
-- Allows shader/meshing code to use the exact colour-map samples without PNG
-- decoding in Lua workers. Biome blending is computed on the world columns.
function M.tint(biomeAt,x,z,foliage)
    local rr,gg,bb=0,0,0
    local field=foliage and "foliageRGB" or "grassRGB"
    for dz=-1,1 do for dx=-1,1 do
        local n=M.climate[biomeAt(x+dx,z+dz)][field]
        rr,gg,bb=rr+(n>>16),gg+(n>>8&255),bb+(n&255)
    end end
    return rr//9,gg//9,bb//9
end
return M
