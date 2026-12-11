-- Java 1.9-style biome, density, carving, deposit and vegetation pipeline.
-- Worker-local state only; no neighbor chunks, bodies, lights or meshes are
-- created by terrain queries. Only the immutable terrain height border is reused.
local W=require "world"
local B=require "blocks"
local Biomes=require "genbiomes"
local Density=require "gendensity"
local Under=require "genunderground"
local Decor=require "gendecor"
local M={}
local codes={plains="p",forest="f",desert="d",snow="s"}
local names={p="plains",f="forest",d="desert",s="snow"}
local WATER,SNOW=11,77
local SKY=15<<W.SKY_SHIFT
local METASHIFT=W.META_SHIFT
local min,max,floor=math.min,math.max,math.floor
local now=taskClock or (Time and Time.clock) or (os and os.clock) or function() return 0 end
local function idx(x,z) return (x&15)+16*(z&15)+1 end

function M.new(seed,forced,version)
    version=version or 3
    local A={}
    local biomes=Biomes.new(seed,forced)
    local D=Density.new(seed)
    local cache,baseRoots={},{}
    local keys,tail={},0
    local capacity=48
    local function memo(k,h,roots)
        if roots then baseRoots[k]=roots end
        if cache[k] then cache[k]=h;return end
        tail=tail%capacity+1
        local old=keys[tail]
        if old then cache[old],baseRoots[old]=nil,nil end
        keys[tail],cache[k]=k,h
    end
    local rootMaps,rootKeys,rootTail={},{},0
    local function saveRootMap(k,v)
        if not rootMaps[k] then
            rootTail=rootTail%40+1
            if rootKeys[rootTail] then rootMaps[rootKeys[rootTail]]=nil end
            rootKeys[rootTail]=k
        end
        rootMaps[k]=v
    end
    local function basic(cx,cz)
        return {cx=cx,cz=cz,height=256,sea=63,biome=biomes.block,biomeQuart=biomes.quart,river=biomes.river}
    end
    local function neighbor(x,z)
        local cx,cz=x//16,z//16
        local k=W.ckey(cx,cz)
        local h=cache[k]
        if not h then
            local roots=version>=4 and {} or nil
            h=D:heights(basic(cx,cz),roots)
            memo(k,h,roots)
        end
        return h[idx(x,z)]
    end
    -- Tree support at the original terrain surface, after caves. Each worker
    -- can reconstruct the same small immutable mask for a neighboring chunk.
    -- A missing root rejects the entire shared tree plan, not just its trunk.
    local function makeRootMap(cx,cz,heights,get)
        local out={}
        for z=cz*16,cz*16+15 do for x=cx*16,cx*16+15 do
            local i=idx(x,z)
            local y=heights[i]
            local id=y and get(x,y,z) or 0
            out[i]=(id==2 or id==3) and y or -1
        end end
        return out
    end
    local function treeGround(x,y,z)
        local cx,cz=x//16,z//16
        local k=W.ckey(cx,cz)
        local roots=rootMaps[k]
        if not roots then
            local ctx=basic(cx,cz)
            local pre=baseRoots[k]
            if not pre then
                pre={}
                local h=D:heights(ctx,pre)
                memo(k,h,pre)
            end
            if Under.canTouchSurface and not Under.canTouchSurface(seed,ctx,pre) then
                saveRootMap(k,pre)
                return pre[idx(x,z)]==y
            end
            local cells={}
            function ctx.get(xx,yy,zz)
                if yy<0 then return 10 end
                if yy>=256 or xx//16~=cx or zz//16~=cz then return 0 end
                return cells[idx(xx,zz)+yy*256] or 0
            end
            function ctx.set(xx,yy,zz,id)
                if yy<0 or yy>=256 or xx//16~=cx or zz//16~=cz then return false end
                cells[idx(xx,zz)+yy*256]=id~=0 and id or nil
                return true
            end
            local h=D:fill(ctx)
            memo(k,h)
            Under.carve(seed,ctx)
            roots=makeRootMap(cx,cz,h,ctx.get)
            saveRootMap(k,roots)
        end
        return roots[idx(x,z)]==y
    end
    function A.biomeAt(x,z)
        x,z=floor(x),floor(z)
        local c=W.chunk(x//16,z//16)
        if c and c.biomeBytes then
            local i=idx(x,z)
            local n=names[c.biomeBytes:sub(i,i)]
            if n then return n end
        end
        return biomes.block(x,z)
    end
    function A.column(x,z)
        x,z=floor(x),floor(z)
        local c=W.chunk(x//16,z//16)
        -- Never invoke density generation on the render/game thread for a query.
        local h=c and c.heightMap and c.heightMap[idx(x,z)]
        return h or W.SEA,A.biomeAt(x,z)
    end
    function A.spawnPoint() return .5,W.SEA+12,.5 end
    local function spawnTest(x,z)
        local c=W.chunk(x//16,z//16)
        if not c or not c.generated then return end
        local h=W.surface(x,z)
        local id=W.get(x,h,z)
        if (B.isLeaves[id] or B.isLog[id]) and c.heightMap then
            h=c.heightMap[idx(x,z)]
            id=W.get(x,h,z)
        end
        if h<1 or W.get(x,h+2,z)~=0 then return end
        local above=W.get(x,h+1,z)
        if above~=0 then return end
        if id==WATER then return h+1.03,1 end
        if id==SNOW then return h+0.125,3 end
        if B.solid[id] and not B.isLog[id] and not B.isLeaves[id] and id~=B.byName.cactus.id then return h+1,4 end
    end
    function A.pickSpawn(x,z)
        x,z=floor(x),floor(z)
        local bestX,bestY,bestZ,bestRating=x,W.SEA+1,z,0
        local function check(xx,zz)
            local y,r=spawnTest(xx,zz)
            if r and r>bestRating then bestX,bestY,bestZ,bestRating=xx,y,zz,r end
            return r==4
        end
        check(x,z)
        for d=1,24 do
            if bestRating>=4 then break end
            for a=-d,d do
                if check(x+a,z-d) or check(x+a,z+d) then break end
                if a>-d and a<d and (check(x-d,z+a) or check(x+d,z+a)) then break end
            end
        end
        return bestX+.5,bestY,bestZ+.5
    end

    function A.generate(c)
        local cx,cz=c.cx,c.cz
        local bx,bz=cx*16,cz*16
        local ex,ez=bx+15,bz+15
        local job=basic(cx,cz)
        local sec=c.sec
        local function address(x,y,z)
            return (x&15)+(z&15)*16+(y&15)*256+1
        end
        function job.get(x,y,z)
            if y<0 then return 10,0 end
            if x<bx or x>ex or z<bz or z>ez or y>=256 then return 0,0 end
            local s=sec[y>>4]
            local v=s and s[address(x,y,z)] or 0
            return v&W.ID_MASK,(v>>METASHIFT)&15
        end
        function job.set(x,y,z,id,meta)
            if x<bx or x>ex or z<bz or z>ez or y<0 or y>=256 then return false end
            local sy=y>>4
            local s=sec[sy]
            if not s then
                if id==0 then return true end
                s=W.section(c,sy,true)
            end
            s[address(x,y,z)]=SKY|id|((meta or 0)<<METASHIFT)
            return true
        end
        job.neighbor=neighbor
        job.vegetationVersion=version>=4 and 1 or 0
        local t=now()
        local biomeBytes={}
        for z=bz,ez do for x=bx,ex do
            biomeBytes[#biomeBytes+1]=codes[biomes.block(x,z)]
        end end
        c.biomeBytes=table.concat(biomeBytes)
        local t1=now()
        local heights=D:fill(job)
        assert(type(heights)=="table" and #heights==256,"terrain density must produce a heightmap")
        c.heightMap=heights
        memo(W.ckey(cx,cz),heights)
        local t2=now()
        local underground
        if Under.carve and Under.deposit then
            Under.carve(seed,job)
            if version>=4 then
                saveRootMap(W.ckey(cx,cz),makeRootMap(cx,cz,heights,job.get))
                job.treeGround=treeGround
            end
            underground=now()
            Under.deposit(seed,job)
        else
            Under.apply(seed,job)
        end
        local t3=now()
        Decor.apply(seed,job)
        local t4=now()
        c.generated=true
        local columns={}
        -- Scans bounded height columns only if cane assets match the top area,
        -- just like the v2 column index; gameplay still tracks new planting.
        local reeds,cactus=B.byName.reeds.id,B.byName.cactus.id
        for z=bz,ez do for x=bx,ex do
            local base=max(1,heights[idx(x,z)]-3)
            for y=base,min(255,base+12) do
                local id=job.get(x,y,z)
                if id==reeds or id==cactus then columns[#columns+1]=(x&15)+(z&15)*16+y*256;break end
            end
        end end
        return columns,{t1-t,t2-t1,(underground or t3)-t2,underground and t3-underground or 0,t4-t3}
    end

    function A.selfCheck()
        local v=biomes.block(0,0)
        return ("GEN%dCHECK: %s version=%d height=256 sea=63 biome=%s"):format(version,codes[v] and "PASS" or "FAIL",version,tostring(v))
    end
    return A
end
return M
