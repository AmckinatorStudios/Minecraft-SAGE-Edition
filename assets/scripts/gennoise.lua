-- Minecraft 1.9 generation samples: Improved Perlin octaves and 2-D Simplex.
-- Arrays are caller-owned and reused across chunks; no random work per sample.
local N={}
local floor,sqrt,max=math.floor,math.sqrt,math.max
local function permutations(r)
    local ox,oy,oz=r:nextDouble()*256,r:nextDouble()*256,r:nextDouble()*256
    local p={}
    for i=0,255 do p[i]=i end
    for i=0,255 do
        local j=i+r:nextInt(256-i)
        p[i],p[j]=p[j],p[i]
        p[i+256]=p[i]
    end
    return {p=p,x=ox,y=oy,z=oz}
end
function N.new(r,count)
    local a={}
    for i=1,count do a[i]=permutations(r) end
    return a
end

local function fade(x) return x*x*x*(x*(x*6-15)+10) end
local function fracAxis(v)
    local i=floor(v)
    local f=v-i
    return i&255,f,fade(f)
end
local function grad(h,x,y,z)
    h=h&15
    local u=h<8 and x or y
    local v=h<4 and y or (h==12 or h==14) and x or z
    return (h&1==0 and u or -u)+(h&2==0 and v or -v)
end
local function mix(a,b,t) return a+t*(b-a) end
local function setupAxis(idx,frac,fadeArr,base,count,step,origin)
    for i=0,count-1 do
        -- Use global coordinates before wrapping the large integral offset.
        -- This makes shared chunk edges use exactly the same double value.
        local v=(base+i)*step
        local whole=floor(v)
        local wrapped=whole<0 and -((-whole)%16777216) or whole%16777216
        idx[i],frac[i],fadeArr[i]=fracAxis(v-whole+wrapped+origin)
    end
end

local work={x={}, xf={}, xt={}, y={}, yf={}, yt={}, z={}, zf={}, zt={}}
function N.octaves(bank,out,x,y,z,nx,ny,nz,dx,dy,dz)
    local count=nx*ny*nz
    for i=1,count do out[i]=0 end
    local factor=1
    local X,XF,XT=work.x,work.xf,work.xt
    local Y,YF,YT=work.y,work.yf,work.yt
    local Z,ZF,ZT=work.z,work.zf,work.zt
    for _,o in ipairs(bank) do
        local p,amp=o.p,1/factor
        setupAxis(X,XF,XT,x,nx,dx*factor,o.x)
        setupAxis(Z,ZF,ZT,z,nz,dz*factor,o.z)
        local k=0
        if ny==1 then
            -- The original 2-D fast path fixes the Y lattice and fractional
            -- coordinate at zero, rather than using the random Y offset.
            for ix=0,nx-1 do
                local xx,fx,tx=X[ix],XF[ix],XT[ix]
                local a,b=p[p[xx]],p[p[xx+1]]
                for iz=0,nz-1 do
                    local zz,fz,tz=Z[iz],ZF[iz],ZT[iz]
                    local a0,a1,b0,b1=a+zz,a+zz+1,b+zz,b+zz+1
                    local low=mix(grad(p[a0],fx,0,fz),grad(p[b0],fx-1,0,fz),tx)
                    local high=mix(grad(p[a1],fx,0,fz-1),grad(p[b1],fx-1,0,fz-1),tx)
                    k=k+1
                    out[k]=out[k]+mix(low,high,tz)*amp
                end
            end
        else
            local yBase=y*dy*factor
            local yStep=dy*factor
            for iy=0,ny-1 do Y[iy],YF[iy],YT[iy]=fracAxis(yBase+iy*yStep+o.y) end
            for ix=0,nx-1 do
                local xx,fx,tx=X[ix],XF[ix],XT[ix]
                local a,b=p[xx],p[xx+1]
                for iz=0,nz-1 do
                    local zz,fz,tz=Z[iz],ZF[iz],ZT[iz]
                    local prev,a0,a1,b0,b1=-1
                    for iy=0,ny-1 do
                        local yy,fy,ty=Y[iy],YF[iy],YT[iy]
                        -- The old bulk implementation caches the X gradients
                        -- across consecutive Y samples in the same lattice cell.
                        if yy~=prev then
                            prev=yy
                            local aa,ab,ba,bb=p[a+yy]+zz,p[a+yy+1]+zz,p[b+yy]+zz,p[b+yy+1]+zz
                            a0=mix(grad(p[aa],fx,fy,fz),grad(p[ba],fx-1,fy,fz),tx)
                            a1=mix(grad(p[ab],fx,fy-1,fz),grad(p[bb],fx-1,fy-1,fz),tx)
                            b0=mix(grad(p[aa+1],fx,fy,fz-1),grad(p[ba+1],fx-1,fy,fz-1),tx)
                            b1=mix(grad(p[ab+1],fx,fy-1,fz-1),grad(p[bb+1],fx-1,fy-1,fz-1),tx)
                        end
                        k=k+1
                        out[k]=out[k]+mix(mix(a0,a1,ty),mix(b0,b1,ty),tz)*amp
                    end
                end
            end
        end
        factor=factor*.5
    end
    return out
end

local gradients={{1,1},{-1,1},{1,-1},{-1,-1},{1,0},{-1,0},{1,0},{-1,0},{0,1},{0,-1},{0,1},{0,-1}}
local skew=(sqrt(3)-1)/2
local unskew=(3-sqrt(3))/6
local function simplexFalloff(h,x,y)
    local w=.5-x*x-y*y
    if w<=0 then return 0 end
    local g=gradients[h%12+1]
    w=w*w
    return w*w*(g[1]*x+g[2]*y)
end
local function simplex(p,x,y)
    local s=(x+y)*skew
    local u,v=x+s,y+s
    local i,j=u<=0 and math.modf(u)-1 or floor(u),v<=0 and math.modf(v)-1 or floor(v)
    local t=(i+j)*unskew
    local a,b=x-(i-t),y-(j-t)
    local ox,oy=0,1
    if a>b then ox,oy=1,0 end
    local ix,iy=i&255,j&255
    return 70*(
        simplexFalloff(p[ix+p[iy]],a,b)+
        simplexFalloff(p[ix+ox+p[iy+oy]],a-ox+unskew,b-oy+unskew)+
        simplexFalloff(p[ix+1+p[iy+1]],a-1+2*unskew,b-1+2*unskew)
    )
end
function N.surface(bank,out,x,z,nx,nz,dx,dz)
    for i=1,nx*nz do out[i]=0 end
    local octave=1
    for _,o in ipairs(bank) do
        local sx,sz,amp=dx*octave,dz*octave,.55/octave
        local k=0
        -- Simplex's second input uses its random Y offset (not Z).
        for iz=0,nz-1 do
            local zz=(z+iz)*sz+o.y
            for ix=0,nx-1 do
                k=k+1
                out[k]=out[k]+simplex(o.p,(x+ix)*sx+o.x,zz)*amp
            end
        end
        octave=octave*.5
    end
    return out
end
function N.simplexPoint(bank,x,z)
    local octave,result=1,0
    for _,o in ipairs(bank) do
        result=result+simplex(o.p,x*octave,z*octave)/octave
        octave=octave*.5
    end
    return result
end
return N
