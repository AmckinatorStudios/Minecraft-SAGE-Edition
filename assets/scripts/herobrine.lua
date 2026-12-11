-- HerobrineEventManager. Read-only observer of the world and camera.
-- Only the timed encounter state is saved; the actor is presentation-only.
local W,B,Box=require("world"),require("blocks"),require("bounds")
local V=require("herobrinevisual")
local H={state="Dormant"}
local min,max,abs,floor,sqrt=math.min,math.max,math.abs,math.floor,math.sqrt
local pi=math.pi
local first,low,high=1800,1200,5400
local enabled,clock,nextAt,rng=false,0,first,918273
local actor,search,probeAt=nil,nil,0
local R=.30
local function random()
    rng=(rng ~ (rng<<13)) & 0xffffffff
    rng=(rng ~ (rng>>17)) & 0xffffffff
    rng=(rng ~ (rng<<5)) & 0xffffffff
    return rng/4294967296
end
local function number(v,lo,hi,fallback)
    if type(v)~="number" or v~=v or v<lo or v>hi then return fallback end
    return v
end
local function drop()
    if actor then V.remove(actor) end
    actor,search=nil,nil
    H.state="Dormant"
end
function H.enabled() return enabled end
function H.setEnabled(on)
    enabled=on==true
    if not enabled then drop() end
end
function H.load(data,on,seed)
    drop()
    data=type(data)=="table" and data or {}
    enabled=data.enabled==true or data.enabled==nil and on==true
    clock=number(data.active,0,1e10,0)
    seed=math.tointeger(seed or 0) or 0
    rng=math.tointeger(number(data.rng,1,0xffffffff,0)) or 0
    if rng==0 then rng=(seed ~ 0x456831db)&0xffffffff; if rng==0 then rng=918273 end end
    nextAt=number(data.nextAt,first,1e10,nil) or (first+random()*720)
    probeAt=0
end
function H.save() return {enabled=enabled,active=clock,nextAt=nextAt,rng=rng} end
local function ready(x,z)
    local c=W.chunk(floor(x)//16,floor(z)//16)
    return c and c.built and c.lit and not c.hidden
end
local function fit(x,y,z)
    local x0,y0,z0,x1,y1,z1=x-R,y+.003,z-R,x+R,y+1.80,z+R
    for i=floor(x0),floor(x1) do for k=floor(z0),floor(z1) do
        if not ready(i,k) then return false end
        for j=floor(y0)-1,floor(y1) do
            local id=W.get(i,j,k)
            if id~=0 and (B.drawKind[id]==4 or Box.overlaps(id,W.meta(i,j,k),i,j,k,x0,y0,z0,x1,y1,z1)) then
                return false
            end
        end
    end end
    return true
end
local function stand(x,z,y0,y1)
    local i,k=floor(x),floor(z)
    if not ready(i,k) then return nil end
    for j=min(W.HEIGHT-1,floor(y1)),max(0,floor(y0)-2),-1 do
        local id=W.get(i,j,k)
        if id~=0 and B.drawKind[id]~=4 and not B.isLeaves[id] and not B.isLog[id] then
            for _,b in ipairs(Box.collision(id,W.meta(i,j,k),i,j,k)) do
                local y=j+b[5]
                if y>=y0 and y<=y1 and x>=i+b[1] and x<=i+b[4] and z>=k+b[3] and z<=k+b[6] and fit(x,y,z) then
                    return y
                end
            end
        end
    end
end
local function direction(x,y,z,xx,yy,zz)
    local dx,dy,dz=xx-x,yy-y,zz-z
    local d=sqrt(dx*dx+dy*dy+dz*dz)
    if d<.00001 then return 0,0,0,0 end
    return dx/d,dy/d,dz/d,d
end
local function viewDot(c,x,y,z)
    local dx,dy,dz=direction(c.x,c.y,c.z,x,y+1.45,z)
    return dx*c.fx+dy*c.fy+dz*c.fz
end
-- Visibility considers collision geometry, not the selectable grass silhouette.
local function rayClear(c,xx,yy,zz)
    local dx,dy,dz,d=direction(c.x,c.y,c.z,xx,yy,zz)
    local x,y,z=floor(c.x),floor(c.y),floor(c.z)
    local function axis(o,p,v)
        if v>0 then return 1,(p+1-o)/v,1/v end
        if v<0 then return -1,(p-o)/v,-1/v end
        return 0,math.huge,math.huge
    end
    local sx,nx,tx=axis(c.x,x,dx)
    local sy,ny,ty=axis(c.y,y,dy)
    local sz,nz,tz=axis(c.z,z,dz)
    local t=0
    while t<d-.1 do
        if not ready(x,z) then return false end
        local id=W.get(x,y,z)
        if Box.isFullCollision(id) then return false end
        if id~=0 then
            for _,b in ipairs(Box.collision(id,W.meta(x,y,z),x,y,z)) do
                if Box.rayBox(b,x,y,z,c.x,c.y,c.z,dx,dy,dz,d-.08) then return false end
            end
        end
        if nx<=ny and nx<=nz then x,t,nx=x+sx,nx,nx+tx
        elseif ny<=nz then y,t,ny=y+sy,ny,ny+ty
        else z,t,nz=z+sz,nz,nz+tz end
    end
    return true
end
local offsets={{1,0},{-1,0},{0,1},{0,-1},{2,0},{-2,0},{0,2},{0,-2},
               {2,2},{2,-2},{-2,2},{-2,-2},{3,1},{-3,-1},{1,-3},{-1,3}}
local function treeNear(x,y,z,c)
    local xi,yi,zi=floor(x),floor(y),floor(z)
    local best,side=nil,false
    local sx,sz=c.x-x,c.z-z
    local len=max(.1,sqrt(sx*sx+sz*sz))
    for _,o in ipairs(offsets) do
        local xx,zz=xi+o[1],zi+o[2]
        if B.isLog[W.get(xx,yi,zz)] and B.isLog[W.get(xx,yi+1,zz)] then
            local tx,tz=xx+.5-x,zz+.5-z
            local front=(tx*sx+tz*sz)/len
            local cross=abs(tx*sz-tz*sx)/len
            if front>0 and front<3.3 and cross<=1.45 then best,side=true,true;break end
            best=true
        end
    end
    return best,side
end
local function walkEnd(x,y,z)
    local start=random()*2*pi
    for i=1,3 do
        local a=start+i*2.0944
        local dx,dz=math.cos(a),math.sin(a)
        local last
        for j=1,5 do
            local xx,zz=x+dx*j*.44,z+dz*j*.44
            if not stand(xx,zz,y-.02,y+.02) then last=nil;break end
            last={x=xx,z=zz}
        end
        if last then return last end
    end
end
local choices={"tree","hill","walking","cave","watch","watch"}
local function propose(p,c,scenario,loose,showFog)
    local angle=random()*2*pi
    local r=20+random()*29
    local x,z=floor(p.x+math.cos(angle)*r)+.5,floor(p.z+math.sin(angle)*r)+.5
    if not ready(x,z) then return end
    -- Early horizontal test, before scanning the terrain. A wide camera still
    -- never receives an actor in the center of the view on its birth frame.
    if viewDot(c,x,p.y,z)>.72 then return end
    local top=W.surface(floor(x),floor(z))
    if top<1 then return end
    local y
    if scenario=="cave" then
        y=stand(x,z,p.y-7,min(p.y+5,top-3))
        if not y or max(W.sky(floor(x),floor(y+1),floor(z)),W.blockLight(floor(x),floor(y+1),floor(z)))>7 then return end
    else
        y=stand(x,z,top-8,top+1.01)
        if not y then return end
    end
    local _,_,_,d=direction(p.x,p.y,p.z,x,y,z)
    if d<20 or d>50 or viewDot(c,x,y,z)>.64 then return end
    local tree,side
    if scenario=="tree" or scenario=="walking" or scenario=="watch" then tree,side=treeNear(x,y,z,c) end
    if scenario=="tree" and not side then return end
    if scenario=="hill" and (y<p.y+2 or W.surface(floor(x)+3,floor(z))>=y-1 and W.surface(floor(x),floor(z)+3)>=y-1) then return end
    if scenario=="walking" and not tree then return end
    if scenario=="watch" and not loose and not tree and (not showFog or d<26) and y<p.y+2 then return end
    local walk=scenario=="walking" and walkEnd(x,y,z) or nil
    if scenario=="walking" and not walk then return end
    -- Uneven tree cover may hide the chest; a glimpse of the head is enough.
    if not rayClear(c,x,y+1.60,z) then return end
    return {x=x,y=y,z=z,walk=walk,scenario=scenario}
end
local function yawTo(x,z,xx,zz) return math.deg(math.atan(x-xx,z-zz)) end
local function approach(a,b,amount)
    local diff=(b-a+180)%360-180
    return a+max(-amount,min(amount,diff))
end
local function start(v,p)
    -- Decide the next date now, so reloading during the encounter cannot repeat it.
    nextAt=clock+low+random()*(high-low)
    local yaw=yawTo(v.x,v.z,p.x,p.z)
    v.yaw,v.headYaw=yaw,yaw
    v.px,v.py,v.pz=v.x,v.y,v.z
    v.prevYaw,v.prevHeadYaw=yaw,yaw
    v.phase,v.amount=0,0
    v.endAt=clock+5+random()*15
    v.follow=random()<.52
    v.vanishWhenAway=random()<.38
    if v.walk then v.walkEndAt=min(v.endAt-.65,clock+3.5+random()*3.5) end
    actor,search=v,nil
    H.state=v.walk and "Walking" or "Watching"
    V.present(v,1)
    if random()<.18 then
        local file=({ "assets/sounds/step/grass1.ogg", "assets/sounds/step/grass3.ogg",
            "assets/sounds/step/stone2.ogg" })[floor(random()*3)+1]
        PlaySound3D(file,Vec3(v.x,v.y,v.z),.15,.74+random()*.18,"ambient",52)
    end
end
local function disappear()
    if actor then V.remove(actor) end
    actor=nil
    H.state="Disappearing"
end
function H.update(dt,p,c,fog)
    if not enabled or dt<=0 then return end
    clock=clock+min(dt,.25)
    if H.state=="Disappearing" then H.state="Dormant";return end
    local v=actor
    if v then
        local _,_,_,d=direction(p.x,p.y,p.z,v.x,v.y,v.z)
        if d<8 or clock>=v.endAt or not ready(v.x,v.z) then disappear();return end
        -- Visibility and geometry only at 8 Hz; interpolate presentation per frame.
        v.frame=(v.frame or 0)+dt
        if v.frame>=.125 then
            local step=min(.18,v.frame)
            v.frame=0
            v.px,v.py,v.pz=v.x,v.y,v.z
            v.prevYaw,v.prevHeadYaw,v.prevPitch=v.yaw,v.headYaw,v.pitch
            v.prevPhase,v.prevAmount=v.phase,v.amount
            if not fit(v.x,v.y,v.z) or not stand(v.x,v.z,v.y-.03,v.y+.03) then disappear();return end
            local dot=viewDot(c,v.x,v.y,v.z)
            if dot>.82 and rayClear(c,v.x,v.y+1.58,v.z) then v.observed=true;v.away=nil
            elseif dot<.48 and v.observed then v.away=v.away or clock end
            if v.away and v.vanishWhenAway and clock-v.away>.65 then disappear();return end
            if v.walk and clock<v.walkEndAt then
                local dx,dz=v.walk.x-v.x,v.walk.z-v.z
                local len=sqrt(dx*dx+dz*dz)
                local distance=min(len,step*.65)
                if len>.05 then
                    local x,z=v.x+dx/len*distance,v.z+dz/len*distance
                    if stand(x,z,v.y-.025,v.y+.025) then
                        v.yaw=approach(v.yaw,yawTo(v.x,v.z,x,z),24)
                        v.x,v.z=x,z
                        v.amount=min(.46,v.amount+.12)
                        v.phase=v.phase+distance*6
                    else v.walk=nil end
                else v.walk=nil end
            else v.walk=nil end
            if not v.walk then H.state="Watching";v.amount=max(0,v.amount-.12) end
            if v.follow then
                local goal=yawTo(v.x,v.z,p.x,p.z)
                local diff=(goal-v.yaw+180)%360-180
                v.headYaw=approach(v.headYaw,v.yaw+max(-70,min(70,diff)),13)
                local horiz=sqrt((p.x-v.x)^2+(p.z-v.z)^2)
                v.pitch=math.deg(math.atan(p.y+1.62-v.y-1.62,max(.01,horiz)))
            end
        end
        V.present(v,min(1,v.frame/.125))
        return
    end
    if clock<nextAt or clock<probeAt then return end
    if not search then search={tries=0,scenario=choices[floor(random()*#choices)+1]} end
    probeAt=clock+.22
    for _=1,2 do
        search.tries=search.tries+1
        local scenario=search.tries<=14 and search.scenario or "watch"
        local pick=propose(p,c,scenario,search.tries>22,fog and fog>.18)
        if pick then start(pick,p);return end
    end
    if search.tries>=30 then search=nil;probeAt=clock+10+random()*12 end
end
return H

