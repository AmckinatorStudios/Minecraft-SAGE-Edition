-- Overworld terrain shape patterned on Minecraft 1.9 (four land biomes).
-- The 5 x 33 x 5 density grid is independent of decoration and residency.
local Noise,Random=require "gennoise",require "genrandom"
local D={}
D.__index=D
D.HEIGHT,D.SEA=256,63
D.BIOME={
    plains={height=.125,variation=.05,temperature=.8,top=2,filler=3},
    forest={height=.1,variation=.2,temperature=.7,top=2,filler=3},
    desert={height=.125,variation=.05,temperature=2,top=8,filler=8},
    snow={height=.125,variation=.05,temperature=0,top=2,filler=3},
}
local RIVER={height=-.5,variation=0}
local AIR,STONE,GRASS,DIRT,SAND,GRAVEL,BEDROCK,WATER,SANDSTONE,ICE=0,1,2,3,8,9,10,11,21,29
local SEA,HEIGHT=D.SEA,D.HEIGHT
local floor,min,max,sqrt=math.floor,math.min,math.max,math.sqrt
local pack,unpack=string.pack,string.unpack
local function f32(x) return (unpack("<f",pack("<f",x))) end
local function mix(a,b,t) return a+t*(b-a) end
local weights={}
for dz=-2,2 do for dx=-2,2 do
    weights[dx+2+5*(dz+2)]=f32(10/f32(sqrt(f32(dx*dx+dz*dz+.2))))
end end
for _,b in pairs(D.BIOME) do b.height,b.variation=f32(b.height),f32(b.variation) end

function D.new(seed)
    local rng=Random.new(seed)
    -- Consume all seven banks in order even when a bank is not sampled.
    return setmetatable({
        lower=Noise.new(rng,16),upper=Noise.new(rng,16),main=Noise.new(rng,8),
        surfaceNoise=Noise.new(rng,4),aux1=Noise.new(rng,10),
        depth=Noise.new(rng,16),aux2=Noise.new(rng,8),
        buffers={lo={},hi={},mix={},depth={},biomes={},density={},surface={},column={}},
        surfaceRand=Random.new(0)
    },D)
end

local function field(self,ctx,nY)
    local b=self.buffers
    local x,z=ctx.cx*4,ctx.cz*4
    local dx,dy=f32(684.412),f32(684.412)
    Noise.octaves(self.lower,b.lo,x,0,z,5,nY,5,dx,dy,dx)
    Noise.octaves(self.upper,b.hi,x,0,z,5,nY,5,dx,dy,dx)
    Noise.octaves(self.main,b.mix,x,0,z,5,nY,5,f32(dx/80),f32(dy/160),f32(dx/80))
    Noise.octaves(self.depth,b.depth,x,0,z,5,1,5,200,1,200)
    local input, river=ctx.biomeQuart, ctx.river
    for ix=-2,6 do for iz=-2,6 do
        local xx,zz=x+ix,z+iz
        b.biomes[(ix+2)*9+(iz+2)]=river and river(xx,zz) and RIVER or D.BIOME[input(xx,zz)] or D.BIOME.plains
    end end
    local k=0
    for ix=0,4 do for iz=0,4 do
        local centerB=b.biomes[(ix+2)*9+iz+2]
        local deviation,base,wSum=0,0,0
        for ox=-2,2 do for oz=-2,2 do
            local other=b.biomes[(ix+2+ox)*9+iz+2+oz]
            local weight=f32(weights[ox+2+5*(oz+2)]/f32(other.height+2))
            if other.height>centerB.height then weight=f32(weight*.5) end
            deviation=f32(deviation+f32(other.variation*weight))
            base=f32(base+f32(other.height*weight))
            wSum=f32(wSum+weight)
        end end
        deviation=f32(f32(f32(deviation/wSum)*f32(.9))+f32(.1))
        base=f32(f32(f32(f32(base/wSum)*4)-1)/8)
        local d=b.depth[ix*5+iz+1]/8000
        if d<0 then d=-d*.3 end
        d=d*3-2
        if d<0 then d=max(d/2,-1)/1.4/2 else d=min(d,1)/8 end
        local center=8.5+(base+d*.2)*(8.5/8)*4
        for iy=0,nY-1 do
            local grad=(iy-center)*6/deviation
            if grad<0 then grad=grad*4 end
            k=k+1
            local limitLo,limitHi=b.lo[k]/512,b.hi[k]/512
            local blend=(b.mix[k]/10+1)*.5
            local value=mix(limitLo,limitHi,max(0,min(1,blend)))-grad
            if iy>29 then
                local fade=f32((iy-29)/3)
                value=value*(1-fade)-10*fade
            end
            b.density[k]=value
        end
    end end
    return b.density
end
function D:field(ctx) return field(self,ctx,33) end

-- For one column, interpolate horizontal density at each of the 33 anchors.
-- Vertical interpolation then needs only one multiply, not six, per voxel.
local function sampleColumn(d,p,lx,lz,nY)
    local base=((lx>>2)*5+(lz>>2))*nY
    local xStride=5*nY
    local u,v=(lx&3)*.25,(lz&3)*.25
    for iy=1,nY do
        local k=base+iy
        p[iy]=mix(mix(d[k],d[k+xStride],u),mix(d[k+nY],d[k+xStride+nY],u),v)
    end
end

local function fill(self,ctx,set,nY,rootEligible)
    local density=field(self,ctx,nY)
    local x0,z0=ctx.cx*16,ctx.cz*16
    local b=self.buffers
    local noise=Noise.surface(self.surfaceNoise,b.surface,x0,z0,16,16,.0625,.0625)
    local p=b.column
    local biomeAt=ctx.biome
    local heights={}
    if not set then
        local guaranteed=true
        for i=1,256 do if noise[i]<-6 then guaranteed=false;break end end
        if guaranteed then
            -- A positive minimum layer thickness can never remove the
            -- highest solid voxel. Profiling an undecorated neighbor does
            -- not need to reproduce bedrock RNG draws or allocate layers.
            for lz=0,15 do for lx=0,15 do
                sampleColumn(density,p,lx,lz,nY)
                local peak=0
                for group=nY-2,0,-1 do
                    local a,h=p[group+1],p[group+2]
                    if a>0 or h>0 then
                        local delta=(h-a)*.125
                        for i=7,0,-1 do
                            if a+delta*i>0 then peak=group*8+i;break end
                        end
                        if peak>0 then break end
                    end
                end
                local i=lz*16+lx+1
                heights[i]=peak
                if rootEligible then
                    local biome=D.BIOME[biomeAt(x0+lx,z0+lz)] or D.BIOME.plains
                    rootEligible[i]=(peak>=SEA-1 and biome.top==GRASS) and peak or -1
                end
            end end
            return heights
        end
    end
    local rand=self.surfaceRand:setSeed(ctx.cx*341873128712+ctx.cz*132897987541)
    local state=rand.state
    -- Population follows the original per-column surface RNG and switches
    -- sand to a deeper sandstone tail once the sandy cover is exhausted.
    for lz=0,15 do for lx=0,15 do
        local i=lz*16+lx+1
        local x,z=x0+lx,z0+lz
        local biome=D.BIOME[biomeAt(x,z)] or D.BIOME.plains
        sampleColumn(density,p,lx,lz,nY)
        for i=nY+1,33 do p[i]=-1 end
        rand.state=state
        local thickness=math.modf(noise[i]/3+3+rand:nextDouble()*.25)
        state=rand.state
        local dep,top,filler=-1,biome.top,biome.filler
        local peak,peakType=-1,AIR
        for group=31,0,-1 do
            local anchor=p[group+1]
            local delta=(p[group+2]-anchor)*.125
            for h=7,0,-1 do
                local y=group*8+h
                local id
                local bits,roll
                repeat
                    state=(state*0x5DEECE66D+11)&0xffffffffffff
                    bits=state>>17
                    roll=bits%5
                until bits-roll+4<0x80000000
                if y<=roll then
                    id=BEDROCK
                elseif anchor+delta*h<=0 then
                    id=y<SEA and WATER or AIR
                    if id==AIR then dep=-1 end
                elseif dep==-1 then
                    if thickness<=0 then top,filler=AIR,STONE
                    elseif y>=SEA-4 and y<=SEA+1 then top,filler=biome.top,biome.filler end
                    if y<SEA and top==AIR then top=biome.temperature<.15 and ICE or WATER end
                    dep=thickness
                    if y>=SEA-1 then id=top
                    elseif y<SEA-7-thickness then top,filler,id=AIR,STONE,GRAVEL
                    else id=filler end
                elseif dep>0 then
                    dep=dep-1
                    id=filler
                    if dep==0 and filler==SAND then
                        state=(state*0x5DEECE66D+11)&0xffffffffffff
                        dep=(state>>46)+max(0,y-63)
                        filler=SANDSTONE
                    end
                else
                    id=STONE
                end
                if id~=AIR then
                    if peak<0 and id~=WATER then peak,peakType=y,id end
                    if set then set(x,y,z,id) end
                end
            end
        end
        heights[i]=peak
        if rootEligible then rootEligible[i]=(peakType==GRASS or peakType==DIRT) and peak or -1 end
    end end
    return heights
end
function D:fill(ctx) return fill(self,ctx,ctx.set,33) end
-- Each Improved gradient dot product is in [-2,2]. With 16 octave
-- amplitudes the normalized lower/upper limits are therefore below 256
-- in absolute value. Here blended variation <= .28 and center < 8.4, so
-- at Y anchor 21 the gradient exceeds 270. No solid can occur higher.
function D:heights(ctx,rootEligible) return fill(self,ctx,nil,22,rootEligible) end
return D
