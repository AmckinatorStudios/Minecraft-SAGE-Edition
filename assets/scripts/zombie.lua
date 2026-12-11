-- Adult zombies: targeting, route budget and fixed-tick life cycle.
local W,B,Box=require("world"),require("blocks"),require("bounds")
local M,Nav,V,A=require("zombiemotion"),require("zombienav"),require("zombievisual"),require("zombieaudio")
local Sky=require("sky")
local Z={list={},CAP=16,MIN=24,MAX=48}
local TICK,R,H=.05,M.R,M.H
local acc,attempt,serial,cursor,tick=0,0,0,1,0
local sin,cos,sqrt,abs,floor,min,max=math.sin,math.cos,math.sqrt,math.abs,math.floor,math.min,math.max
local function clamp(a,l,h) return max(l,min(h,a)) end
local function dist2(x,y,z,a,b,c) return (x-a)^2+(y-b)^2+(z-c)^2 end
local function angleDiff(a,b) return (a-b+180)%360-180 end
local function turn(a,b,maxDelta) return (a+clamp(angleDiff(b,a),-maxDelta,maxDelta)+180)%360-180 end
local function heading(x,z) return math.deg(math.atan(-x,-z)) end
local function spawnable(x,y,z,p,sub)
    if y<1 or y+2>=W.HEIGHT or not M.active(x+.5,z+.5) then return false end
    local d=dist2(x+.5,y,z+.5,p.x,p.y,p.z)
    if d<Z.MIN^2 or d>Z.MAX^2 then return false end
    local ground=W.get(x,y-1,z)
    if ground==0 or M.water(ground) or B.isLeaves[ground] or not M.support(x+.5,y,z+.5) then return false end
    if M.water(W.get(x,y,z)) or M.water(W.get(x,y+1,z)) or not M.fits(x+.5,y,z+.5) then return false end
    if max(W.blockLight(x,y,z),W.sky(x,y,z)-sub)>7 or max(W.blockLight(x,y+1,z),W.sky(x,y+1,z)-sub)>7 then return false end
    for _,v in ipairs(Z.list) do if dist2(x+.5,y,z+.5,v.x,v.y,v.z)<2.25 then return false end end
    return true
end
function Z.spawn(x,y,z)
    if #Z.list>=Z.CAP then return nil end
    serial=serial+1
    local yaw=math.random()*360-180
    local v={x=x,y=y,z=z,px=x,py=y,pz=z,hp=20,age=0,yaw=yaw,pyaw=yaw,
        headYaw=yaw,prevHeadYaw=yaw,pitch=0,prevPitch=0,
        vx=0,vy=0,vz=0,phase=0,amount=0,prevPhase=0,prevAmount=0,
        hurt=0,hitCooldown=0,burn=0,attack=0,swingTimer=0,deathTimer=0,
        id=serial,away=0,routeAt=0,wanderAt=15+math.random(0,28),seen=0,behavior="idle",lineAt=0,
        onGround=M.support(x,y,z)}
    Z.list[#Z.list+1]=v
    return v
end
local function spawnAround(p,sub)
    for i=1,6 do
        local a=math.random()*math.pi*2
        local r=sqrt(25^2+math.random()*(43^2-25^2))
        local x,z=floor(p.x+cos(a)*r),floor(p.z+sin(a)*r)
        if M.active(x,z) then
            local top=W.surface(x,z)+1
            if i%2==1 then
                if spawnable(x,top,z,p,sub) then return Z.spawn(x+.5,top,z+.5) end
            else
                local y0=min(top-1,floor(p.y)+math.random(-4,5))
                for y=y0,max(1,y0-6),-1 do
                    if spawnable(x,y,z,p,sub) then return Z.spawn(x+.5,y,z+.5) end
                end
            end
        end
    end
end
local function remove(i)
    V.remove(Z.list[i])
    Z.list[i]=Z.list[#Z.list]; Z.list[#Z.list]=nil
end
function Z.clear()
    for i=#Z.list,1,-1 do remove(i) end
    acc,attempt,serial,cursor,tick=0,0,0,1,0
end
-- Sight uses collision boxes, not the selectable foliage outline; a plant does not hide the player.
local function sight(v,p)
    local ox,oy,oz=v.x,v.y+1.72,v.z
    local dx,dy,dz=p.x-ox,p.y+1.62-oy,p.z-oz
    local len=sqrt(dx*dx+dy*dy+dz*dz)
    if len<1e-5 then return true end
    dx,dy,dz=dx/len,dy/len,dz/len
    local x,y,z=floor(ox),floor(oy),floor(oz)
    local function axis(o,k,d)
        if d>0 then return 1,(k+1-o)/d,1/d
        elseif d<0 then return -1,(k-o)/d,-1/d end
        return 0,math.huge,math.huge
    end
    local sx,nx,tx=axis(ox,x,dx)
    local sy,ny,ty=axis(oy,y,dy)
    local sz,nz,tz=axis(oz,z,dz)
    local t=0
    while t<len do
        if not M.active(x,z) then return false end
        local id=W.get(x,y,z)
        if Box.isFullCollision(id) then return false end
        if id~=0 then
            for _,q in ipairs(Box.collision(id,W.meta(x,y,z),x,y,z)) do
                if Box.rayBox(q,x,y,z,ox,oy,oz,dx,dy,dz,len) then return false end
            end
        end
        -- Fences and gates can occlude above their own voxel.
        local base=W.get(x,y-1,z)
        if base~=0 and Box.isCompound(base) and not Box.isFullCollision(base) then
            for _,q in ipairs(Box.collision(base,W.meta(x,y-1,z),x,y-1,z)) do
                if q[5]>1 and Box.rayBox(q,x,y-1,z,ox,oy,oz,dx,dy,dz,len) then return false end
            end
        end
        if nx<=ny and nx<=nz then x,t,nx=x+sx,nx,nx+tx
        elseif ny<=nz then y,t,ny=y+sy,ny,ny+ty
        else z,t,nz=z+sz,nz,nz+tz end
    end
    return true
end
local function kill(v,byPlayer)
    if v.deathTimer>0 then return end
    v.hp,v.deathTimer,v.armsRaised=0,1,false
    v.path,v.job,v.goal=nil,nil,nil
    A.death(v)
    if byPlayer then
        require("experience").spawn(v.x,v.y+.25,v.z,5)
    end
end
local function retarget(v,p,immune,d)
    if immune or d>40^2 then v.seen=0;v.visible=false
    elseif v.age%5==v.id%5 or d<2.1^2 and v.attack==0 then
        v.visible=sight(v,p)
        if v.visible then v.seen=60; v.lastX,v.lastY,v.lastZ=p.x,p.y,p.z end
    end
    if v.seen>0 then v.seen=v.seen-1 end
    local chase=v.seen>0
    if v.chase~=chase then
        v.chase,v.path,v.job,v.goal,v.routeAt=chase,nil,nil,nil,v.age
        v.chaseTicks=0
        v.idleGoal,v.direct,v.lineAt=nil,false,0
        if not chase then v.wanderAt=v.age+15+math.random(0,22) end
    end
    return chase
end
local function request(v,x,y,z)
    v.goal={x=x,y=y,z=z}
    v.job=Nav.begin(v.x,v.y,v.z,x,y,z)
    v.routeAt=v.age+10+v.id%7
end
-- Can the entire collision footprint walk this local segment on continuous
-- support? Sight alone is not enough: a low wall, a ledge or a hole can be
-- below the eye ray. Stairs and jumps stay with the surface graph.
local function walkLine(v,x,y,z,cap)
    local dx,dz=x-v.x,z-v.z
    local d=sqrt(dx*dx+dz*dz)
    if d<.04 then return abs(y-v.y)<.22 end
    local range=min(cap or 6,d)
    if d<=range+.001 and abs(y-v.y)>.20 then return false end
    local n=math.ceil(range/.36)
    local floorY=v.y
    for i=1,n do
        local f=range*i/(n*d)
        local h=Nav.stand(v.x+dx*f,v.z+dz*f,floorY,floorY-.15,floorY+.15)
        if not h or abs(h-v.y)>.20 then return false end
        floorY=h
    end
    return true
end
local function unit(v,x,z)
    local dx,dz=x-v.x,z-v.z
    local d=sqrt(dx*dx+dz*dz)
    if d<.045 then return 0,0,false end
    return dx/d,dz/d,false
end
local function enterIdle(v,quick)
    v.behavior,v.idleGoal,v.path,v.job,v.goal="idle",nil,nil,nil,nil
    v.wanderAt=v.age+(quick and (12+math.random(0,16)) or (20+math.random(0,25)))
    v.idleLook=v.yaw+math.random(-38,38)
end
local function wander(v)
    local g=v.idleGoal
    if g then
        if dist2(v.x,v.y,v.z,g.x,g.y,g.z)<.24^2 then enterIdle(v,false);return 0,0,false end
        if v.directIdle then
            if v.age%7==v.id%7 and not walkLine(v,g.x,g.y,g.z,5) then enterIdle(v,true);return 0,0,false end
            return unit(v,g.x,g.z)
        end
        if not v.path and not v.job then enterIdle(v,true) end
        return nil
    end
    v.behavior="idle"
    if not v.onGround or v.age<v.wanderAt then return 0,0,false end
    local start=math.rad(v.yaw)+math.random()*math.pi*2
    local fallback
    for i=1,6 do
        local a=start+i*2.39996323
        local r=i<=3 and (2.3+math.random()*2.3) or (1.2+math.random())
        local x,z=v.x+cos(a)*r,v.z+sin(a)*r
        local y=Nav.stand(x,z,v.y,v.y-1,v.y+1)
        if y then
            local here={x=x,y=y,z=z}
            if walkLine(v,x,y,z,5) then
                v.behavior,v.idleGoal,v.directIdle="wander",here,true
                return unit(v,x,z)
            end
            fallback=fallback or here
        end
    end
    if fallback then
        v.behavior,v.idleGoal,v.directIdle="wander",fallback,false
        request(v,fallback.x,fallback.y,fallback.z)
    else
        enterIdle(v,true)
    end
    return 0,0,false
end
local function hunt(v,p,close)
    if close then
        v.behavior,v.path,v.job,v.direct="attack",nil,nil,false
        return 0,0,false
    end
    local x,y,z=v.lastX,v.lastY,v.lastZ
    if v.visible then x,y,z=p.x,p.y,p.z end
    if v.age>=v.lineAt or not v.visible and v.direct then
        local was=v.direct
        v.direct=v.visible and v.onGround and walkLine(v,x,y,z,6) or false
        v.lineAt=v.age+(v.direct and 5 or 7)+v.id%3
        if v.direct then v.path,v.job,v.goal=nil,nil,nil
        elseif was then v.routeAt=v.age end
    end
    if v.direct then
        v.behavior="direct"
        return unit(v,x,z)
    end
    v.behavior="route"
    if v.age>=v.routeAt and not v.job and (not v.path or not v.goal
       or dist2(v.goal.x,v.goal.y,v.goal.z,x,y,z)>1.35^2) then request(v,x,y,z) end
    return nil
end
local function steer(v)
    local path,i=v.path,v.pathIndex
    if not path then return 0,0,false end
    local node=path[i]
    while node and (node.x-v.x)^2+(node.z-v.z)^2<.20^2 and abs(node.y-v.y)<.18 do
        i=i+1; node=path[i]
    end
    v.pathIndex=i
    if not node then v.path=nil;v.routeAt=min(v.routeAt,v.age+2);return 0,0,false end
    if v.age%5==v.id%5 and (not Nav.valid(node) or i>1 and v.onGround and abs(v.y-path[i-1].y)<.15
         and not Nav.edge(path[i-1],node)) then
        v.path=nil;v.job=nil;v.routeAt=v.age
        return 0,0,false
    end
    local dx,dz=node.x-v.x,node.z-v.z
    local d=sqrt(dx*dx+dz*dz)
    if d<1e-5 then return 0,0,false end
    local jump=node.jump and node.y>v.y+.59 and d<=1.1
    return dx/d,dz/d,jump
end
local function serviceRoutes()
    -- Round-robin with both an expansion ceiling and a wall-time budget.
    local n=#Z.list
    if n==0 then return end
    local budget=40
    local deadline=Time.clock()+.0015
    for _=1,n do
        cursor=(cursor-1)%n+1
        local v=Z.list[cursor]
        cursor=cursor+1
        if v.job then
            local path,done,count=Nav.advance(v.job,min(6,budget))
            budget=budget-(count or 0)
            if done then
                v.job=nil
                if path and #path>0 then v.path,v.pathIndex=path,1
                elseif not v.path then v.routeAt=max(v.routeAt,v.age+16) end
            end
            if budget<=0 or Time.clock()>=deadline then break end
        end
    end
end
local function separation(v,dx,dz)
    -- Gentle crowd repulsion, still swept against world boxes.
    for _,o in ipairs(Z.list) do
        if o~=v and o.hp>0 and abs(o.y-v.y)<1.35 then
            local x,z=v.x-o.x,v.z-o.z
            local d=x*x+z*z
            if d<.55^2 and d>1e-6 then
                local s=sqrt(d)
                dx,dz=dx+x/s*(.55-s)*.7,dz+z/s*(.55-s)*.7
            end
        end
    end
    local l=sqrt(dx*dx+dz*dz)
    if l>1 then return dx/l,dz/l end
    return dx,dz
end
local function tickOne(v,P,immune,sun)
    local p=P.pos
    local d=dist2(v.x,v.y,v.z,p.x,p.y,p.z)
    if not M.active(v.x,v.z) or d>64^2 or v.y<0 then return false end
    v.age=v.age+1
    v.away=d>40^2 and v.away+1 or 0
    if v.away>600 then return false end
    v.px,v.py,v.pz,v.pyaw=v.x,v.y,v.z,v.yaw
    v.prevHeadYaw,v.prevPitch,v.prevPhase,v.prevAmount=v.headYaw,v.pitch,v.phase,v.amount
    v.hurt,v.attack,v.hitCooldown,v.swingTimer=max(0,v.hurt-1),max(0,v.attack-1),max(0,v.hitCooldown-1),max(0,v.swingTimer-1)
    if v.deathTimer>0 then
        v.deathTimer=v.deathTimer+1
        v.amount=v.amount*.6
        return v.deathTimer<=20
    end
    if v.age%20==v.id%20 then
        local x,y,z=floor(v.x),floor(v.y+1.72),floor(v.z)
        if sun and W.sky(x,y,z)==15 and W.surface(x,z)<y then v.burn=160 end
        if M.water(W.get(x,floor(v.y+.2),z)) then v.burn=0 end
        if v.burn>0 then
            v.hp,v.hurt=v.hp-1,max(v.hurt,3)
            if v.hp<=0 then kill(v,false);return true end
            A.hurt(v)
        end
    end
    v.burn=max(0,v.burn-1)
    local chase=retarget(v,p,immune,d)
    local inReach=chase and v.visible and d<=(R*4)^2+(P.WIDTH or .6)
    local dx,dz,jump
    if chase then dx,dz,jump=hunt(v,p,inReach) else dx,dz,jump=wander(v) end
    if dx==nil then dx,dz,jump=steer(v) end
    if dx~=0 or dz~=0 then
        v.yaw=turn(v.yaw,heading(dx,dz),60)
        -- Turn before accelerating, without drifting off narrow paths.
        dx,dz=separation(v,dx,dz)
    elseif chase then v.yaw=turn(v.yaw,heading(v.lastX-v.x,v.lastZ-v.z),24) end
    local hx,hy,hz=dx,0,dz
    if chase then hx,hy,hz=v.lastX-v.x,v.lastY+1.62-v.y-1.72,v.lastZ-v.z
    elseif v.behavior=="idle" and v.idleLook then
        local look=math.rad(v.idleLook); hx,hz=-sin(look),-cos(look)
    end
    if abs(hx)+abs(hz)>.0001 then
        local want=v.yaw+clamp(angleDiff(heading(hx,hz),v.yaw),-75,75)
        v.headYaw=turn(v.headYaw,want,30)
    else v.headYaw=turn(v.headYaw,v.yaw,12) end
    v.pitch=turn(v.pitch,clamp(math.deg(math.atan(hy,sqrt(hx*hx+hz*hz))),-40,40),30)
    if chase then v.chaseTicks=v.chaseTicks+1 end
    v.armsRaised=chase and v.chaseTicks>=5 and v.attack<10 or false
    if inReach and v.attack==0 and sight(v,p) then
        v.attack,v.swingTimer=20,6
        require("hurt").attack("zombie",3)
    end
    local walk,wet,blocked=M.advance(v,dx,dz,chase and 1 or .86,jump)
    if blocked and v.direct then
        v.lineAt=v.age
        if walk<.008 then v.direct=false;v.routeAt=v.age end
    end
    if (abs(dx)+abs(dz)>.001) and walk<.008 and v.onGround then
        v.stuck=(v.stuck or 0)+1
        if v.stuck>=8 then
            if chase then v.path,v.job=nil,nil;v.routeAt,v.lineAt=v.age,v.age
            else enterIdle(v,true) end
            v.stuck=0
        end
    else v.stuck=0 end
    local amount=min(1,walk*4)
    v.amount=v.amount+(amount-v.amount)*.4
    v.phase=v.phase+v.amount
    A.tick(v,walk,v.onGround,wet)
    return true
end
function Z.update(dt,P)
    local immune=require("interact").creative or P.flying
    local rain,thunder=Sky.rain or 0,Sky.thunder or 0
    local sub=Sky.skylightSubtracted(Sky.angle,rain,thunder)
    local sun=Sky.sunBrightness(Sky.angle,0,0)>.58 and rain<.35
    acc=min(acc+dt,TICK*5)
    local stepped=false
    while not require("coop").guest() and acc+1e-9>=TICK do
        stepped=true
        acc=max(0,acc-TICK);attempt=attempt+1;tick=tick+1
        for i=#Z.list,1,-1 do
            local v=Z.list[i]
            local target=require("coopgame").closestPlayer(v.x,v.y,v.z,P)
            if not require("coopgame").withPlayer(target,function()
                return tickOne(v,target,require("interact").creative or target.flying,sun)
            end) then remove(i) end
        end
        if attempt>=30 then
            attempt=0
            if #Z.list<Z.CAP then spawnAround(P.pos,sub) end
        end
    end
    if stepped then serviceRoutes() end
    for _,v in ipairs(Z.list) do V.present(v,require("coop").guest() and math.min(1,acc/.1) or acc/TICK) end
end
local function rayBox(v,ox,oy,oz,dx,dy,dz,reach)
    local lo,hi=0,reach
    local function axis(o,d,a,b)
        if abs(d)<1e-8 then return o>=a and o<=b end
        local t,u=(a-o)/d,(b-o)/d
        if t>u then t,u=u,t end
        lo,hi=max(lo,t),min(hi,u)
        return lo<=hi
    end
    if axis(ox,dx,v.x-R,v.x+R) and axis(oy,dy,v.y,v.y+H)
       and axis(oz,dz,v.z-R,v.z+R) then return lo end
end
function Z.raycast(ox,oy,oz,dx,dy,dz,reach)
    local best
    for _,v in ipairs(Z.list) do
        if v.hp>0 then
            local t=rayBox(v,ox,oy,oz,dx,dy,dz,reach)
            if t and t<reach then best,reach=v,t end
        end
    end
    return best,reach
end
function Z.attack(v,P,held)
    if v.hp<=0 then return false end
    local dmg=require("pig").attackDamage(held)
    if not P.onGround and P.vel.y<0 and not P.inWater and not P.onLadder and not P.flying then dmg=dmg*1.5 end
    if v.hitCooldown>10 then
        if dmg<=(v.lastDamage or 0) then return false end
        local excess=dmg-v.lastDamage
        v.hp,v.lastDamage=v.hp-excess,dmg
    else
        v.hp,v.hurt,v.hitCooldown,v.lastDamage=v.hp-dmg,10,20,dmg
        local dx,dz=v.x-P.pos.x,v.z-P.pos.z
        local len=max(.01,sqrt(dx*dx+dz*dz))
        v.vx,v.vz=v.vx*.5+.4*dx/len,v.vz*.5+.4*dz/len
        if v.onGround then v.vy=min(.4,(v.vy or 0)*.5+.4) end
        if v.hp>0 then A.hurt(v) end
    end
    v.lastX,v.lastY,v.lastZ=P.pos.x,P.pos.y,P.pos.z
    v.seen=60
    local item=held and B.byId[held.id]
    if item and item.tool and item.tool~="hoe" and not require("interact").creative then
        require("inventory").wearTool()
    end
    require("hud").addExhaustion(.3)
    if v.hp<=0 then kill(v,true) end
    return true
end
local netFields={"x","y","z","yaw","headYaw","pitch","hp","age","phase","amount","hurt","burn","attack","swingTimer","deathTimer"}
function Z.netState()
    local out={}
    for _,v in ipairs(Z.list) do
        local s={id=v.id};for _,k in ipairs(netFields) do s[k]=v[k] end;out[#out+1]=s
    end
    return out
end
function Z.netSync(states,keep)
    local byId,seen={},{}
    for _,v in ipairs(Z.list) do byId[v.id]=v end
    for _,s in ipairs(states) do
        local v=byId[s.id] or Z.spawn(s.x,s.y,s.z)
        if v then
            v.id=s.id;v.px,v.py,v.pz,v.pyaw=v.x,v.y,v.z,v.yaw
            v.prevHeadYaw,v.prevPitch,v.prevPhase,v.prevAmount=v.headYaw,v.pitch,v.phase,v.amount
            for _,k in ipairs(netFields) do v[k]=s[k] end;seen[v]=true
        end
    end
    for i=#Z.list,1,-1 do if not keep and not seen[Z.list[i]] then remove(i) end end
    acc=0
end
function Z.netRemove(id)
    -- Preserve live objects without reapplying serialized fields.
    local target
    for _,e in ipairs(Z.list) do if e.id==id then target=e;break end end
    if not target then return end
    for i=#Z.list,1,-1 do if Z.list[i]==target then remove(i);break end end
end
return Z

