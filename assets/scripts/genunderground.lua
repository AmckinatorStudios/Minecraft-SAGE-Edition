-- Classic Overworld underground pass, independent of chunk load order.
local R=require "genrandom"
local U={}
local floor,ceil,min,max,sqrt=math.floor,math.ceil,math.min,math.max,math.sqrt
local sin,cos,pi=math.sin,math.cos,math.pi
local AIR,STONE,GRASS,DIRT,SAND,GRAVEL,WATER,SANDSTONE=0,1,2,3,8,9,11,21
local GRANITE,DIORITE,ANDESITE=209,210,211
local RANGE,SPAN=8,112
local scale=65536/(2*pi)
local function trunc(x) return x<0 and ceil(x) or floor(x) end
-- Classic MathHelper-style grid rather than changing tunnel turns per platform.
local function s(a) return sin((trunc(a*10430.378)&65535)/scale) end
local function c(a) return sin((trunc(a*10430.378+16384)&65535)/scale) end
local function natural(id) return id==STONE or id==GRANITE or id==DIORITE or id==ANDESITE end
local function diggable(id)
    return natural(id) or id==DIRT or id==GRASS or id==SAND or
           id==GRAVEL or id==SANDSTONE or id==30 or id==28 or id==77
end

local function carve(ctx,bx,bz,x,y,z,h,v,ridge)
    local x0,x1=max(bx,floor(x-h)-1),min(bx+15,floor(x+h)+1)
    local z0,z1=max(bz,floor(z-h)-1),min(bz+15,floor(z+h)+1)
    local y0,y1=max(1,floor(y-v)-1),min(248,floor(y+v)+1)
    if x0>x1 or z0>z1 or y0>y1 then return end
    local roots=ctx.surfaceProbe
    if roots then
        local ih,iv=1/h,1/v
        for zz=z0,z1 do
            local nz=(zz+.5-z)*ih
            local base=1+(zz&15)*16
            for xx=x0,x1 do
                local yy=roots[base+(xx&15)]
                if yy and yy>=y0 and yy<=y1 then
                    local nx=(xx+.5-x)*ih
                    local r2=nx*nx+nz*nz
                    local ny=(yy+.5-y)*iv
                    if r2<1 and ((ridge and r2*ridge[yy]+ny*ny/6<1)
                              or (not ridge and ny>-.7 and r2+ny*ny<1)) then
                        ctx.surfaceHit=true
                        return
                    end
                end
            end
        end
        return
    end
    local get,set=ctx.get,ctx.set
    -- Scan the boundary shell first; do not puncture an existing body of water.
    for xx=x0,x1 do for zz=z0,z1 do
        if xx==x0 or xx==x1 or zz==z0 or zz==z1 then
            for yy=y0-1,y1+1 do if get(xx,yy,zz)==WATER then return end end
        elseif get(xx,y0-1,zz)==WATER or get(xx,y1+1,zz)==WATER then return end
    end end
    local iv,ih=1/v,1/h
    for xx=x0,x1 do
        local nx=(xx+.5-x)*ih
        local xx2=nx*nx
        if xx2<1 then
            for zz=z0,z1 do
                local nz=(zz+.5-z)*ih
                local r2=xx2+nz*nz
                if r2<1 then
                    local hadGrass=false
                    for yy=y1,y0,-1 do
                        local ny=(yy+.5-y)*iv
                        local inside
                        if ridge then
                            inside=r2*ridge[yy]+ny*ny/6<1
                        else
                            inside=ny>-.7 and r2+ny*ny<1
                        end
                        if inside then
                            local id=get(xx,yy,zz)
                            if id==GRASS then hadGrass=true end
                            if diggable(id) and not ((id==SAND or id==GRAVEL) and get(xx,yy+1,zz)==WATER) then
                                set(xx,yy,zz,AIR)
                                -- No lava yet: leave deep cells as air.
                                if hadGrass and get(xx,yy-1,zz)==DIRT then
                                    set(xx,yy-1,zz,ctx.biome(xx,zz)=="desert" and SAND or GRASS)
                                end
                            end
                        end
                    end
                end
            end
        end
    end
end

local walkCave
walkCave=function(ctx,bx,bz,seed,x,y,z,size,yaw,pitch,step,last,vertical)
    local rand=R.new(seed)
    if last<=0 then last=SPAN-rand:nextInt(SPAN//4) end
    local room=step<0
    if room then step=last//2 end
    local fork=rand:nextInt(last//2)+last//4
    local lowDamping=rand:nextInt(6)==0
    local dp,dy=0,0
    local cx,cz=bx+8,bz+8
    for i=step,last-1 do
        local radius=1.5+s(i*pi/last)*size
        local h=c(pitch)
        x,y,z=x+c(yaw)*h,y+s(pitch),z+s(yaw)*h
        pitch=pitch*(lowDamping and .92 or .7)+dp*.1
        yaw=yaw+dy*.1
        dp=dp*.9+(rand:nextFloat()-rand:nextFloat())*rand:nextFloat()*2
        dy=dy*.75+(rand:nextFloat()-rand:nextFloat())*rand:nextFloat()*4
        if not room and i==fork and size>1 and last>0 then
            local branch=rand:nextLong()
            walkCave(ctx,bx,bz,branch,x,y,z,rand:nextFloat()*.5+.5,yaw-pi/2,pitch/3,i,last,1)
            if ctx.surfaceHit then return end
            branch=rand:nextLong()
            walkCave(ctx,bx,bz,branch,x,y,z,rand:nextFloat()*.5+.5,yaw+pi/2,pitch/3,i,last,1)
            return
        end
        if room or rand:nextInt(4)~=0 then
            local a,b,left=x-cx,z-cz,last-i
            local bound=size+18
            if a*a+b*b-left*left>bound*bound then return end
            if math.abs(a)<=16+2*radius and math.abs(b)<=16+2*radius then
                carve(ctx,bx,bz,x,y,z,radius,radius*vertical)
            end
            if room or ctx.surfaceHit then return end
        end
    end
end

local function walkRavine(ctx,bx,bz,seed,x,y,z,size,yaw,pitch)
    local rand=R.new(seed)
    local last=SPAN-rand:nextInt(SPAN//4)
    -- A ravine retains the same vertical profile along its entire path.
    local ridge={}
    local weight=1.0
    for y0=0,255 do
        if y0==0 or rand:nextInt(3)==0 then
            local f=rand:nextFloat()
            weight=1+f*rand:nextFloat()
        end
        ridge[y0]=weight*weight
    end
    local dp,dy=0,0
    for i=0,last-1 do
        local r=1.5+s(i*pi/last)*size
        local h=r*(rand:nextFloat()*.25+.75)
        local v=r*3*(rand:nextFloat()*.25+.75)
        local p=c(pitch)
        x,y,z=x+c(yaw)*p,y+s(pitch),z+s(yaw)*p
        pitch=pitch*.7+dp*.05
        yaw=yaw+dy*.05
        dp=dp*.8+(rand:nextFloat()-rand:nextFloat())*rand:nextFloat()*2
        dy=dy*.5+(rand:nextFloat()-rand:nextFloat())*rand:nextFloat()*4
        if rand:nextInt(4)~=0 then
            local a,b,left=x-(bx+8),z-(bz+8),last-i
            local bound=size+18
            if a*a+b*b-left*left>bound*bound then return end
            if math.abs(a)<=16+2*h and math.abs(b)<=16+2*h then carve(ctx,bx,bz,x,y,z,h,v,ridge) end
            if ctx.surfaceHit then return end
        end
    end
end

local function systems(seed,ctx,bx,bz)
    local r=R.new(seed)
    local sx,sz=r:nextLong(),r:nextLong()
    for ax=ctx.cx-RANGE,ctx.cx+RANGE do
        for az=ctx.cz-RANGE,ctx.cz+RANGE do
            r:setSeed((ax*sx)~(az*sz)~seed)
            local count=r:nextInt(r:nextInt(r:nextInt(15)+1)+1)
            if r:nextInt(7)==0 then
                for _=1,count do
                    local x=ax*16+r:nextInt(16)
                    local y=r:nextInt(r:nextInt(120)+8)
                    local z=az*16+r:nextInt(16)
                    local branches=1
                    if r:nextInt(4)==0 then
                        local a=r:nextLong()
                        local t=1+r:nextFloat()*6
                        walkCave(ctx,bx,bz,a,x,y,z,t,0,0,-1,-1,.5)
                        if ctx.surfaceHit then return end
                        branches=branches+r:nextInt(4)
                    end
                    for _j=1,branches do
                        local yaw,pitch=r:nextFloat()*2*pi,(r:nextFloat()-.5)*.25
                        local size=r:nextFloat()*2+r:nextFloat()
                        if r:nextInt(10)==0 then size=size*(r:nextFloat()*r:nextFloat()*3+1) end
                        local a=r:nextLong()
                        walkCave(ctx,bx,bz,a,x,y,z,size,yaw,pitch,0,0,1)
                        if ctx.surfaceHit then return end
                    end
                end
            end
        end
    end
    for ax=ctx.cx-RANGE,ctx.cx+RANGE do
        for az=ctx.cz-RANGE,ctx.cz+RANGE do
            r:setSeed((ax*sx)~(az*sz)~seed)
            if r:nextInt(50)==0 then
                local x=ax*16+r:nextInt(16)
                local y=r:nextInt(r:nextInt(40)+8)+20
                local z=az*16+r:nextInt(16)
                local yaw,pitch=r:nextFloat()*2*pi,(r:nextFloat()-.5)*.25
                local size=(r:nextFloat()*2+r:nextFloat())*2
                walkRavine(ctx,bx,bz,r:nextLong(),x,y,z,size,yaw,pitch)
                if ctx.surfaceHit then return end
            end
        end
    end
end

-- size = ellipsoid chain length, not the guaranteed quantity of replacements.
local ORES={
    {DIRT,33,10,256},{GRAVEL,33,8,256},
    {GRANITE,33,10,80},{DIORITE,33,10,80},{ANDESITE,33,10,80},
    {13,17,20,128},{14,9,20,64},{15,9,2,32},
    {48,8,8,16},{16,8,1,16},{49,7,1,false}
}
-- Skip nonvisible ellipsoid chains without touching the decoration stream.
-- Every step consumes exactly two 48-bit LCG outputs for nextDouble().
local jumps={}
do
    local mask=(1<<48)-1
    local m,a=1,0
    for k=1,66 do
        m=(m*0x5DEECE66D)&mask
        a=(a*0x5DEECE66D+11)&mask
        if k%2==0 then jumps[k//2]={m,a} end
    end
end
local function vein(r,ctx,bx,bz,x,y,z,size,id)
    local angle=r:nextFloat()*pi
    local ax,az=s(angle)*size/8,c(angle)*size/8
    local ya,yb=y+r:nextInt(3)-2,y+r:nextInt(3)-2
    local mx,mz=x+8,z+8
    local live=mx+math.abs(ax)+5>=bx and mx-math.abs(ax)-5<bx+16 and
               mz+math.abs(az)+5>=bz and mz-math.abs(az)-5<bz+16
    if not live then
        local j=jumps[size]
        r.state=(r.state*j[1]+j[2])&((1<<48)-1)
        return
    end
    local get,set=ctx.get,ctx.set
    for i=0,size-1 do
        local t=i/size
        local diameter=(s(pi*t)+1)*(r:nextDouble()*size/16)+1
        do
            local xx,yy,zz=mx+ax*(1-2*t),ya+(yb-ya)*t,mz+az*(1-2*t)
            local radius=diameter/2
            local x0,x1=max(bx,floor(xx-radius)),min(bx+15,floor(xx+radius))
            local z0,z1=max(bz,floor(zz-radius)),min(bz+15,floor(zz+radius))
            local y0,y1=max(1,floor(yy-radius)),min(255,floor(yy+radius))
            for i0=x0,x1 do
                local a=(i0+.5-xx)/radius
                local a2=a*a
                if a2<1 then
                    for j0=y0,y1 do
                        local b=(j0+.5-yy)/radius
                        local ab=a2+b*b
                        if ab<1 then
                            for k0=z0,z1 do
                                local d=(k0+.5-zz)/radius
                                if ab+d*d<1 and natural(get(i0,j0,k0)) then set(i0,j0,k0,id) end
                            end
                        end
                    end
                end
            end
        end
    end
end

local function odd(n)
    local half=(n//2)+((n<0 and n%2~=0) and 1 or 0)
    return half*2+1
end

local function deposit(seed,ctx,bx,bz)
    local r=R.new(seed)
    local sx,sz=odd(r:nextLong()),odd(r:nextLong())
    -- The +8 center offsets used by the classic generator place these starts
    -- within four population tiles. Replaying all four removes load-order seams.
    for ax=ctx.cx-1,ctx.cx do
        for az=ctx.cz-1,ctx.cz do
            r:setSeed(((ax*sx)+(az*sz))~seed)
            for _,v in ipairs(ORES) do
                local id,size,count,hi=v[1],v[2],v[3],v[4]
                for _=1,count do
                    local x=ax*16+r:nextInt(16)
                    local y=hi and r:nextInt(hi) or r:nextInt(16)+r:nextInt(16)
                    local z=az*16+r:nextInt(16)
                    vein(r,ctx,bx,bz,x,y,z,size,id)
                end
            end
        end
    end
end

-- Geometry-only surface preflight. False means none of the proposed cuts can
-- remove its corresponding root block. True may be suppressed by water.
function U.canTouchSurface(seed,ctx,roots)
    local proxy={cx=ctx.cx,cz=ctx.cz,surfaceProbe=roots}
    systems(seed,proxy,ctx.cx*16,ctx.cz*16)
    return proxy.surfaceHit==true
end

function U.carve(seed,ctx)
    systems(seed,ctx,ctx.cx*16,ctx.cz*16)
end
function U.deposit(seed,ctx)
    deposit(seed,ctx,ctx.cx*16,ctx.cz*16)
end
function U.apply(seed,ctx)
    U.carve(seed,ctx)
    U.deposit(seed,ctx)
end
return U
