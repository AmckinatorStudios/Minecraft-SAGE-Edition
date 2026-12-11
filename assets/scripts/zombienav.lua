-- Incremental ground A*: vertices are standing surfaces, not passable block IDs.
local W, Bo = require("world"), require("bounds")
local N = {}
local floor, abs, min, max, sqrt = math.floor, math.abs, math.min, math.max, math.sqrt
local R, H, EPS = .30, 1.95, .001
local LIMIT, RANGE = 864, 27
local dirs={{1,0},{-1,0},{0,1},{0,-1},{1,1},{1,-1},{-1,1},{-1,-1},{2,0},{-2,0},{0,2},{0,-2}}

local function resident(x,z)
    local c=W.chunk(x//16,z//16)
    return c and c.lit and c.built and not c.hidden
end

local function blocked(x,y,z)
    local xl,zl,xh,zh=x-R,z-R,x+R,z+R
    local l,r,f,b=floor(xl+EPS),floor(xh-EPS),floor(zl+EPS),floor(zh-EPS)
    if not resident(l,f) or not resident(r,b) or not resident(l,b) or not resident(r,f) then return true end
    for by=floor(y)-1,floor(y+H-EPS) do
        for bx=l,r do for bz=f,b do
            local id=W.get(bx,by,bz)
            if id~=0 and Bo.overlaps(id,W.meta(bx,by,bz),bx,by,bz,xl+EPS,y+EPS,zl+EPS,xh-EPS,y+H-EPS,zh-EPS) then return true end
        end end
    end
    return false
end

local function heights(x,z,low,high)
    local result, seen={},{}
    if not resident(floor(x),floor(z)) then return result end
    local xl,zl,xh,zh=x-R,z-R,x+R,z+R
    local l,r,f,bzMax=floor(x-EPS),floor(x+EPS),floor(z-EPS),floor(z+EPS)
    for yy=min(W.HEIGHT-1,floor(high)),max(0,floor(low)-2),-1 do
        for bx=l,r do for bz=f,bzMax do
            local id=W.get(bx,yy,bz)
            if id~=0 then
                for _,b in ipairs(Bo.collision(id,W.meta(bx,yy,bz),bx,yy,bz)) do
                    local h=yy+b[5]
                    -- A center resting on a seam may use either side, but a
                    -- nearby diagonal corner alone is never a standing node.
                    if h>=low-EPS and h<=high+EPS and not seen[h] and
                       x>=bx+b[1]-EPS and x<=bx+b[4]+EPS and z>=bz+b[3]-EPS and z<=bz+b[6]+EPS then
                        seen[h]=true
                        if not blocked(x,h,z) then result[#result+1]=h end
                    end
                end
            end
        end end
    end
    return result
end

function N.stand(x,z,y,minY,maxY)
    local best,delta=nil,math.huge
    for _,h in ipairs(heights(x,z,minY or y-3,maxY or y+1)) do
        local d=abs(h-y)
        if d<delta then best,delta=h,d end
    end
    return best
end
function N.valid(n)
    return N.stand(n.x,n.z,n.y,n.y-.01,n.y+.01)~=nil
end
function N.edge(a,b)
    local rise=b.y-a.y
    if rise>1.001 or rise< -3.001 then return false end
    local jump=rise>.6
    local top=max(a.y,b.y)
    if jump and (blocked(a.x,top,a.z) or blocked(a.x,top+.18,a.z) or blocked(b.x,top+.18,b.z)) then return false end
    -- Sweep the entire footprint between centers. Descents traverse at the
    -- launch height before falling; ascents clear the ledge before crossing.
    for i=1,4 do
        local t=i*.25
        if blocked(a.x+(b.x-a.x)*t,top,a.z+(b.z-a.z)*t) then return false end
    end
    return true
end
local function rounded(v) return floor(v*2+.5) end
local function centered(i) return i*.5 end
local function key(ix,y,iz) return ix..":"..floor(y*64+.5)..":"..iz end
local function metric(x,y,z,gx,gy,gz)
    local dx,dz=abs(gx-x),abs(gz-z)
    return max(dx,dz)+.41421356237*min(dx,dz)+abs(gy-y)*.19
end
local function less(a,b) return a.f<b.f or a.f==b.f and a.h<b.h end
local function push(heap,n)
    local i=#heap+1
    while i>1 do
        local p=i//2
        if not less(n,heap[p]) then break end
        heap[i]=heap[p]; i=p
    end
    heap[i]=n
end
local function pop(heap)
    local first,last=heap[1],heap[#heap]
    heap[#heap]=nil
    if #heap==0 then return first end
    local i=1
    while i*2<=#heap do
        local c=i*2
        if c<#heap and less(heap[c+1],heap[c]) then c=c+1 end
        if not less(heap[c],last) then break end
        heap[i]=heap[c]; i=c
    end
    heap[i]=last
    return first
end
local function route(job,n)
    if n==nil or not n.parent then return nil end
    local back,out={},{}
    while n do back[#back+1]=n; n=n.parent end
    -- Include the snapped start only when it is a real move, to avoid aiming
    -- around a corner from an offset within the same grid cell.
    local first=back[#back]
    local dx,dz=first.x-job.x,first.z-job.z
    if dx*dx+dz*dz>.0256 and abs(first.y-job.y)<.25 then
        out[1]={x=first.x,y=first.y,z=first.z,jump=false}
    end
    for i=#back-1,1,-1 do
        local a,b=back[i+1],back[i]
        out[#out+1]={x=b.x,y=b.y,z=b.z,jump=b.y-a.y>.6}
    end
    return out
end

function N.begin(x,y,z,gx,gy,gz)
    local ix,iz=rounded(x),rounded(z)
    local sx,sz,sy=0,0,nil
    local cost=math.huge
    -- The actor may be between quantized cells or briefly airborne.
    for dz=-1,1 do for dx=-1,1 do
        local xx,zz=centered(ix+dx),centered(iz+dz)
        local yy=N.stand(xx,zz,y,y-1,y+.601)
        if yy then
            local d=(xx-x)^2+(zz-z)^2+abs(yy-y)*.9
            if d<cost then
                sx,sy,sz,cost=xx,yy,zz,d
            end
        end
    end end
    local j={x=x,y=y,z=z,gx=gx,gy=gy,gz=gz,heap={},nodes={},vis=0}
    if sy then
        local h=metric(sx,sy,sz,gx,gy,gz)
        local n={x=sx,y=sy,z=sz,g=0,h=h,f=h}
        j.nodes[key(rounded(sx),sy,rounded(sz))]=n
        push(j.heap,n); j.best=n
    end
    return j
end

function N.advance(j,budget)
    local consumed=0
    while consumed<budget and #j.heap>0 and j.vis<LIMIT do
        local a=pop(j.heap)
        local ix,iz=rounded(a.x),rounded(a.z)
        if j.nodes[key(ix,a.y,iz)]==a and not a.closed then
            a.closed=true
            j.vis,consumed=j.vis+1,consumed+1
            if a.h<j.best.h-.001 then j.best=a end
            if abs(a.x-j.gx)<=.40 and abs(a.z-j.gz)<=.40 and abs(a.y-j.gy)<=.62 then
                return route(j,a),true,consumed
            end
            for i,d in ipairs(dirs) do
                local nx,nz=ix+d[1],iz+d[2]
                local x,z=centered(nx),centered(nz)
                if abs(x-j.x)<=RANGE and abs(z-j.z)<=RANGE then
                    for _,y in ipairs(heights(x,z,a.y-3,a.y+1)) do
                        local rise=y-a.y
                        local g=a.g+(i<=4 and .5 or i<=8 and .70710678118 or 1)+max(0,rise)*.32+max(0,-rise)*.19+(rise>.6 and .26 or 0)
                        local k=key(nx,y,nz)
                        if (i<=8 or abs(rise)>.1) and (not j.nodes[k] or g<j.nodes[k].g-.001) and N.edge(a,{x=x,y=y,z=z}) then
                            local h=metric(x,y,z,j.gx,j.gy,j.gz)
                            local n={x=x,y=y,z=z,g=g,h=h,f=g+h,parent=a}
                            j.nodes[k]=n; push(j.heap,n)
                        end
                    end
                end
            end
        else
            -- Stale open entries still count against the slice budget.
            consumed=consumed+1
        end
    end
    if #j.heap==0 or j.vis>=LIMIT then return route(j,j.best),true,consumed end
    return nil,false,consumed
end
return N
