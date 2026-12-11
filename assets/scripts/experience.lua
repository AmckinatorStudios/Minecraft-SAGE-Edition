-- XP owns simulation, rendering and persistence, but not loot, UI or audio.
local W,B,Bo,Fi,Resident=require "world",require "blocks",require "bounds",require "fluidinteraction",require "resident"
local X={level=0,progress=0,total=0}
local values={1,3,7,17,37,73,149,307,617,1237,2477}
local floor,min,max,sqrt,abs=math.floor,math.min,math.max,math.sqrt,math.abs
local HALF,STEP,EPS=.25,.05,1e-8
local LIMIT=2147483647
local ICE,WATER=B.byName.ice.id,B.byName.water.id
local ORB_MAT="assets/materials/experience_orb.sagemat"
local SHADOW_MAT="assets/materials/shadow.sagemat"
local axes={"x","y","z"}
local all,list,flights={},{},{}
local live=Resident.new(Resident.present)
local acc,clock,cooldown,lastLevel,targX,targY,targZ=0,0,0,-100
local changed=true

function X.toNext(level)
    if level>=30 then return 112+(level-30)*9 end
    if level>=15 then return 37+(level-15)*5 end
    return 7+level*2
end
function X.threshold(level)
    if level>=30 then local n=level-30; return 1395+n*(224+9*(n-1))//2 end
    if level>=15 then local n=level-15; return 315+n*(74+5*(n-1))//2 end
    return level*(level+6)
end
local function levelFor(total)
    local lo,hi=0,32768
    while lo+1<hi do
        local mid=(lo+hi)//2
        if X.threshold(mid)<=total then lo=mid else hi=mid end
    end
    return lo
end
local function finite(a) return type(a)=="number" and a==a and abs(a)<math.huge end
local function safe(a,fallback,lo,hi)
    if not finite(a) then return fallback end
    return min(hi,max(lo,a))
end
local function setTotal(total)
    X.total=total
    X.level=levelFor(total)
    X.progress=total-X.threshold(X.level)
end
function X.add(amount,P)
    if not finite(amount) or amount<1 then return 0 end
    local oldLevel,oldTotal=X.level,X.total
    setTotal(min(LIMIT,oldTotal+min(LIMIT,floor(amount))))
    local milestone=(oldLevel//5+1)*5
    if X.level>=milestone and P and X.onLevel and clock-lastLevel>=100 then
        lastLevel=clock
        local p=P.pos
        X.onLevel(p.x,p.y,p.z,milestone)
    end
    return X.total-oldTotal
end
function X.splitValue(amount)
    for i=#values,1,-1 do
        if amount>=values[i] then return values[i],i-1 end
    end
    return 0,0
end
function X.spriteIndex(amount) local _,i=X.splitValue(amount);return i end
local function insert(e)
    e.px,e.py,e.pz=e.x,e.y,e.z
    e.slot=#all+1
    all[e.slot]=e
    live:set(e,e.x,e.z,e)
end
local function remove(e)
    live:erase(e)
    local i,last=e.slot,all[#all]
    all[#all]=nil
    if last~=e then all[i],last.slot=last,i end
    e.slot=nil
end
function X.spawn(x,y,z,amount,rng)
    if not finite(x) or not finite(y) or not finite(z) or not finite(amount) then return 0 end
    amount=min(LIMIT,floor(amount))
    rng=rng or math.random
    local count=0
    while amount>0 do
        local value,i=X.splitValue(amount)
        insert {x=x,y=y,z=z,vx=(rng()-.5)*.4,vy=rng()*.4,vz=(rng()-.5)*.4,
            amount=value,sprite=i,age=0,delay=0}
        amount,count=amount-value,count+1
    end
    changed=changed or count>0
    return count
end

function X.SpawnExperience(position,amount)
    if not position then return 0 end
    return X.spawn(position.x,position.y,position.z,amount)
end

-- Reuse collision cells within each tick. Separate arrays avoid a Lua table
-- or temporary closures per probe; edits are observed on the next tick.
local memo,ids,tops={},{},{}
local function memoId(x,y,z)
    local k=((x & 0x3ffffff)<<36)|((z & 0x3ffffff)<<10)|(y & 0x3ff)
    local id=ids[k]
    if id==nil then id=W.get(x,y,z);ids[k]=id end
    return id,k
end
local function memoCell(x,y,z)
    local id,k=memoId(x,y,z)
    if not B.solid[id] then return nil end
    local b=memo[k]
    if b==nil then
        b=Bo.collision(id,W.meta(x,y,z),x,y,z)
        memo[k]=b
        local top=-math.huge
        for i=1,#b do top=max(top,y+b[i][5]) end
        tops[k]=top
    end
    return b,tops[k]
end

-- Gather the potential colliders once, then clip Y/X/Z in the existing
-- voxel collision order. This avoids tripling the world-query footprint.
local gx,gy,gz,gbox={},{},{},{}
local function gather(x,y,z,vx,vy,vz)
    local n,top=0,-math.huge
    local x0,x1=floor(x-HALF+min(vx,0)+EPS),floor(x+HALF+max(vx,0)-EPS)
    local y0,y1=floor(y-HALF+min(vy,0)+EPS)-1,floor(y+HALF+max(vy,0)-EPS)
    local z0,z1=floor(z-HALF+min(vz,0)+EPS),floor(z+HALF+max(vz,0)-EPS)
    for yy=y0,y1 do for zz=z0,z1 do for xx=x0,x1 do
        local coll,t=memoCell(xx,yy,zz)
        if coll and #coll>0 then
            n=n+1
            if t>top then top=t end
            gx[n],gy[n],gz[n],gbox[n]=xx,yy,zz,coll
        end
    end end end
    return n,top
end
local low,high,bases={},{},{}
local function move(e,a,d,n)
    if d==0 then return 0 end
    local key=axes[a]
    low[1],low[2],low[3]=e.x-HALF,e.y-HALF,e.z-HALF
    high[1],high[2],high[3]=e.x+HALF,e.y+HALF,e.z+HALF
    local u,v=a%3+1,(a+1)%3+1
    local lu,lv,hu,hv=low[u],low[v],high[u],high[v]
    local la,ha=low[a],high[a]
    local positive=d>0
    for i=1,n do
        bases[1],bases[2],bases[3]=gx[i],gy[i],gz[i]
        local ba,bu,bv=bases[a],bases[u],bases[v]
        for _,b in ipairs(gbox[i]) do
            if hu>bu+b[u]+EPS and lu<bu+b[u+3]-EPS and hv>bv+b[v]+EPS and lv<bv+b[v+3]-EPS then
                local p,q=ba+b[a],ba+b[a+3]
                if positive and ha<=p+EPS then d=min(d,max(0,p-ha))
                elseif not positive and la>=q-EPS then d=max(d,min(0,q-la)) end
            end
        end
    end
    e[key]=e[key]+d
    return d
end
local function flow(e)
    local x,y,z=e.x,e.y,e.z
    -- Cheap dry case, with full shape-aware sampling only for water.
    for yy=floor(y-HALF),floor(y+HALF-EPS) do
        for zz=floor(z-HALF),floor(z+HALF-EPS) do
            for xx=floor(x-HALF),floor(x+HALF-EPS) do
                if memoId(xx,yy,zz)==WATER then
                    local wet,_,fx,fy,fz=Fi.sample(x-HALF,y-HALF,z-HALF,x+HALF,y+HALF,z+HALF,true)
                    if wet then
                        local k=Fi.IMPULSE
                        e.vx,e.vy,e.vz=e.vx+fx*k,e.vy+fy*k,e.vz+fz*k
                    end
                    return
                end
            end
        end
    end
end
local function physics(e,tx,ty,tz)
    e.px,e.py,e.pz=e.x,e.y,e.z
    flow(e)
    local vx,vy,vz=e.vx,e.vy-.03,e.vz
    if tx then
        local dx,dy,dz=tx-e.x,ty-e.y,tz-e.z
        local dd=dx*dx+dy*dy+dz*dz
        if dd<64 and dd>1e-8 then
            local d=sqrt(dd)
            local k=(1-d*.125)^2*.1/d
            vx,vy,vz=vx+dx*k,vy+dy*k,vz+dz*k
        end
    end
    local n,top=gather(e.x,e.y,e.z,vx,vy,vz)
    if n==0 then
        e.x,e.y,e.z=e.x+vx,e.y+vy,e.z+vz
        e.vx,e.vy,e.vz=vx*.98,vy*.98,vz*.98
        return
    end
    local dy=move(e,2,vy,n)
    local ground=vy<0 and dy>vy+EPS
    if vy>0 and dy<vy-EPS then vy=0 end
    if top<=e.y-HALF+EPS then
        e.x,e.z=e.x+vx,e.z+vz
    else
        if abs(move(e,1,vx,n)-vx)>EPS then vx=0 end
        if abs(move(e,3,vz,n)-vz)>EPS then vz=0 end
    end
    local f=.98
    if ground then f=f*(memoId(floor(e.x),floor(e.y-HALF-.005),floor(e.z))==ICE and .98 or .6) end
    e.vx,e.vy,e.vz=vx*f,vy*.98*(ground and -.9 or 1),vz*f

end
local function prioritize(e,p,P)
    local hw=(P.WIDTH or .6)*.5+HALF
    return abs(p.x-e.x)<hw and abs(p.z-e.z)<hw
        and e.y+HALF>p.y and e.y-HALF<p.y+(P.HEIGHT or 1.8)
end
local function eligible(P)
    return P and P.pos and P.alive~=false and P.canCollectExperience~=false and (P.health==nil or P.health>0)
end

function X.tick(P)
    clock=clock+1
    if cooldown>0 then cooldown=cooldown-1 end
    if not next(live.active) then return end
    local p=eligible(P) and P.pos
    if not p then targX=nil
    elseif clock%4==1 or not targX then
        local x,y,z=P.eye()
        targX,targY,targZ=x,(y+p.y)*.5,z
    end
    -- A chunk crossing can alter the active map. Snapshot references,
    -- not copies of the physics data; never modify during pairs().
    local n=0
    for _,e in pairs(live.active) do n=n+1;list[n]=e end
    for i=1,n do
        local e=list[i];list[i]=nil
        e.age=e.age+1
        if e.delay>0 then e.delay=e.delay-1 end
        local collector=require("coopgame").closestPlayer(e.x,e.y,e.z,P)
        local cp=eligible(collector) and collector.pos
        local tx,ty,tz
        if cp then tx,ty,tz=collector.eye();ty=(ty+cp.y)*.5 end
        physics(e,tx,ty,tz)
        if e.age>=6000 or e.y< -10 then remove(e)
        else
            if floor(e.px)//16~=floor(e.x)//16 or floor(e.pz)//16~=floor(e.z)//16 then live:set(e,e.x,e.z,e) end
            if cp and live.active[e] and e.delay==0 and cooldown==0 and prioritize(e,cp,collector) then
                cooldown=2
                require("coopgame").withPlayer(collector,function() return X.add(e.amount,collector) end)
                if X.onPickup then X.onPickup(cp.x,cp.y+.9,cp.z) end
                flights[#flights+1]={x=e.x,y=e.y,z=e.z,age=e.age,sprite=e.sprite,start=clock}
                remove(e)
            end
        end
    end
    for k in pairs(memo) do memo[k]=nil;tops[k]=nil end
    for k in pairs(ids) do ids[k]=nil end
    changed=true
end

local obj,shadow,batch,shadowBatch,cam
local shown,shadowShown=false,false
local buf={position={},normal={},uv={},uv2={},index={}}
local shbuf={position={},uv={},uv2={},index={}}
local indices={1,2,3,1,3,4}
local signsX={-.15,.15,.15,-.15}
local signsY={-.15,-.15,.15,.15}
local sprites,shadowUV={},{1,1,1,0,0,0,0,1}
for i=0,10 do
    local u,v=(i%4)*.25,1-(i//4)*.25
    sprites[i]={u,v-.25,u+.25,v-.25,u+.25,v,u,v}
end
local function quad(a,n,x,y,z,dx,dy,dz,uvs,age,mode)
    local p,r,u,t=a.position,a.normal,a.uv,a.uv2
    for i=1,4 do
        local at=(n+i-1)*3
        -- The small planar offsets make mesh CPU bounds conservative.
        p[at+1],p[at+2],p[at+3]=x+signsX[i],y+signsY[i],z
        r[at+1],r[at+2],r[at+3]=dx,dy,dz
        at=(n+i-1)*2
        u[at+1],u[at+2],t[at+1],t[at+2]=uvs[i*2-1],uvs[i*2],age,mode*4+i-1
    end
    local j=n//4*6
    for i=1,6 do a.index[j+i]=n+indices[i] end
end
local function shadowQuad(a,n,x,y,z,alpha)
    for i=1,4 do
        local k=(n+i-1)*3
        a.position[k+1],a.position[k+2],a.position[k+3]=x+signsX[i],y,z+signsY[i]
        k=(n+i-1)*2
        a.uv[k+1],a.uv[k+2],a.uv2[k+1],a.uv2[k+2]=shadowUV[i*2-1],shadowUV[i*2],alpha,0
    end
    local j=n//4*6
    for i=1,6 do a.index[j+i]=n+indices[i] end
end
local function supportY(e)
    local x,z=floor(e.x),floor(e.z)
    local bottom=e.y-HALF
    local yy=floor(bottom+.01)
    for y=yy,yy-1,-1 do
        local coll=memoCell(x,y,z)
        local best
        if coll then
            for _,b in ipairs(coll) do
                local h=y+b[5]
                if h<=bottom+.02 and (not best or best<h)
                    and e.x>=x+b[1] and e.x<=x+b[4] and e.z>=z+b[3] and e.z<=z+b[6] then best=h end
            end
        end
        if best then return best end
    end
end
local function trim(a,n) for i=#a,n+1,-1 do a[i]=nil end end
local function upload(o,m,a,n,was,materialName)
    if n==0 then
        if was then o.Transform.Scale=Vec3(.0001,.0001,.0001) end
        return false
    end
    trim(a.position,n*3)
    if a.normal then trim(a.normal,n*3) end
    trim(a.uv,n*2);trim(a.uv2,n*2);trim(a.index,n//4*6)
    m.clear()
    m.arrays(a)
    m.apply(o)
    if not was then
        SetMaterial(o,materialName)
        local r=o:GetRenderer()
        r.CastShadows,r.InReflections=false,false
        o.Transform.Scale=Vec3(1,1,1)
    end
    return true
end
function X.init()
    if obj then return end
    obj,shadow=SpawnObject("Experience Billboards"),SpawnObject("Experience Shadows")
    batch,shadowBatch=mesh(),mesh()
end
local nShown=0
local function inView(view,dx,dy,dz,w,h,margin)
    local depth=dx*view.fx+dy*view.fy+dz*view.fz
    return depth>=-margin
       and abs(dx*view.rx+dy*view.ry+dz*view.rz)<=max(0,depth)*w+margin
       and abs(dx*view.ux+dy*view.uy+dz*view.uz)<=max(0,depth)*h+margin
end
local lastView={}
local function render(P,partial,view)
    if not obj then return end
    if not next(live.active) and #flights==0 and not shown and not shadowShown then return end
    local cx,cy,cz
    local width,height
    if view then
        cx,cy,cz=view.x,view.y,view.z
        local screen=UIScreenSize()
        height=math.tan(math.rad(view.fov)*.5)+.08
        width=height*(screen.x/max(1,screen.y))+.08
        -- Rebuild even between sim ticks on a fast turn or teleport. The
        -- expanded frustum keeps sprites at the edge stable during bob.
        if not lastView.x or abs(cx-lastView.x)+abs(cy-lastView.y)+abs(cz-lastView.z)>.25
            or view.fx*lastView.fx+view.fy*lastView.fy+view.fz*lastView.fz<.999
            or lastView.width~=width or lastView.height~=height then changed=true end
    else
        cam=cam or FindObject("Player Camera")
        local c=cam and cam:WorldPosition()
        if c then cx,cy,cz=c.x,c.y,c.z else cx,cy,cz=P.eye() end
    end
    local vx,vy,vz=P.viewEye()
    SetMaterialParam(ORB_MAT,"uOrbTarget",Vec3(vx,vy-.5,vz))
    SetMaterialParam(ORB_MAT,"uOrbFraction",partial)
    if not changed then return end
    if view then
        lastView.x,lastView.y,lastView.z=cx,cy,cz
        lastView.fx,lastView.fy,lastView.fz=view.fx,view.fy,view.fz
        lastView.width,lastView.height=width,height
    end
    local n,s=0,0
    for _,e in pairs(live.active) do
        local dx,dy,dz=e.x-cx,e.y-cy,e.z-cz
        local d2=dx*dx+dy*dy+dz*dz
        if d2<9216 and (not view or inView(view,dx,dy,dz,width,height,
            .65+abs(e.x-e.px)+abs(e.y-e.py)+abs(e.z-e.pz))) then
            quad(buf,n,e.px,e.py,e.pz,e.x-e.px,e.y-e.py,e.z-e.pz,sprites[e.sprite],e.age,0)
            n=n+4
            if d2<144 and e.y-HALF>-1 and s<2048 then
                local h=supportY(e)
                if h then
                    local alpha=.22*(1-max(0,e.y-HALF-h))
                    if alpha>.03 then shadowQuad(shbuf,s,e.x,h+.015625,e.z,alpha);s=s+4 end
                end
            end
        end
    end
    for i=#flights,1,-1 do
        local f=flights[i]
        local a=clock-f.start
        if a>=3 then flights[i]=flights[#flights];flights[#flights]=nil
        else
            quad(buf,n,f.x,f.y,f.z,0,0,0,sprites[f.sprite],f.age+a,1+a)
            n=n+4
        end
    end
    -- One shared upload for visible billboards, one for nearby ground shadows.
    -- The GPU performs final exact clipping and depth testing.
    shown=upload(obj,batch,buf,n,shown,ORB_MAT)
    shadowShown=upload(shadow,shadowBatch,shbuf,s,shadowShown,SHADOW_MAT)
    nShown=n//4
    for k in pairs(memo) do memo[k]=nil;tops[k]=nil end
    for k in pairs(ids) do ids[k]=nil end
    -- Applying a mesh can instantiate a material; uniforms are also set next frame.
    SetMaterialParam(ORB_MAT,"uOrbTarget",Vec3(vx,vy-.5,vz))
    SetMaterialParam(ORB_MAT,"uOrbFraction",partial)
    changed=false
end
function X.update(dt,P,view)
    acc=acc+min(max(0,dt),.25)
    while not require("coop").guest() and acc+1e-9>=STEP do
        X.tick(P)
        acc=max(0,acc-STEP)
    end
    render(P,require("coop").guest() and math.min(1,acc/.2) or acc/STEP,view)
end
function X.count() return #all end
function X.activeCount() local n=0;for _ in pairs(live.active) do n=n+1 end;return n end
function X.visibleCount() return nShown end
function X.serialize()
    local orbs={}
    for i,e in ipairs(all) do
        orbs[i]={x=e.x,y=e.y,z=e.z,vx=e.vx,vy=e.vy,vz=e.vz,amount=e.amount,age=e.age,delay=e.delay}
    end
    return {total=X.total,orbs=orbs,cooldown=cooldown,soundDelay=max(0,100-clock+lastLevel)}
end
function X.clear()
    live:clear()
    all,list,flights={},{},{}
    acc,clock,cooldown,lastLevel,targX=0,0,0,-100,nil
    setTotal(0)
    nShown,changed,lastView=0,true,{}
    if shown then obj.Transform.Scale=Vec3(.0001,.0001,.0001);shown=false end
    if shadowShown then shadow.Transform.Scale=Vec3(.0001,.0001,.0001);shadowShown=false end
end
function X.load(saved)
    X.clear()
    if type(saved)~="table" then return end
    setTotal(floor(safe(saved.total,0,0,LIMIT)))
    cooldown=floor(safe(saved.cooldown,0,0,2))
    lastLevel=floor(safe(saved.soundDelay,0,0,100))-100
    if type(saved.orbs)~="table" then return end
    for _,e in ipairs(saved.orbs) do
        if type(e)=="table" and finite(e.x) and finite(e.y) and finite(e.z)
            and abs(e.x)<33554432 and abs(e.z)<33554432 and e.y>=-10 and e.y<2048 then
            local value=floor(safe(e.amount,0,0,2477))
            local age=floor(safe(e.age,0,0,6000))
            if value>0 and age<6000 then
                insert { x=e.x,y=e.y,z=e.z, vx=safe(e.vx,0,-12,12),vy=safe(e.vy,0,-12,12),vz=safe(e.vz,0,-12,12),
                    amount=value,sprite=X.spriteIndex(value),age=age,delay=floor(safe(e.delay,0,0,40)) }
            end
        end
    end
end
function X.personal(total)
    total=floor(safe(total,0,0,LIMIT))
    local level=levelFor(total)
    return {total=total,level=level,progress=total-X.threshold(level)}
end
local netSerial=0
function X.netState()
    local out={}
    for _,e in ipairs(all) do
        if live.active[e] then
            if not e.networkId then netSerial=netSerial+1;e.networkId=netSerial end
            if #out>=128 then break end
            out[#out+1]={id=e.networkId,x=e.x,y=e.y,z=e.z,amount=e.amount,age=e.age,delay=e.delay}
        end
    end
    return out
end
function X.netSync(states,keep)
    local byId,seen={},{}
    for _,e in ipairs(all) do if e.networkId then byId[e.networkId]=e end end
    for _,d in ipairs(states) do
        local e=byId[d.id]
        if not e then
            e={networkId=d.id,x=d.x,y=d.y,z=d.z,vx=0,vy=0,vz=0};insert(e)
        end
        e.px,e.py,e.pz=e.x,e.y,e.z;e.x,e.y,e.z=d.x,d.y,d.z
        e.amount,e.sprite,e.age,e.delay=d.amount,X.spriteIndex(d.amount),d.age,d.delay
        seen[e]=true;live:set(e,e.x,e.z,e)
    end
    for i=#all,1,-1 do if not keep and not seen[all[i]] then remove(all[i]) end end
    acc=0;changed=true
end
function X.netRemove(id)
    -- Preserve live objects without reapplying serialized fields.
    local target
    for _,e in ipairs(all) do if e.networkId==id then target=e;break end end
    if not target then return end
    remove(target);changed=true
end
return X
