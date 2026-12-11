-- 1.7.10-style thrown snowball. All gameplay units are blocks/tick.
local W,B,Bo=require "world",require "blocks",require "bounds"
local Pig,Pf,Snd=require "pig",require "pfx",require "sounds"
local Light=require "lightmap"
local Fi=require "fluidinteraction"
local S={}
local TICK,SPEED,GRAVITY,RADIUS=.05,1.5,.03,.125
local TEX="assets/textures/items/snowball.png"
local PIXEL="sagecraft_thrown_snowball"
local items,acc={},0
local textureReady=false
local floor,min,max=math.floor,math.min,math.max
local rnd=math.random
S.stats={thrown=0,hit=0,puffs=0}

local function pixels()
    if not textureReady then
        local src=texture.load(TEX,"sagecraft_thrown_snowball_src")
        local dst=texture(PIXEL,src.width,src.height)
        dst.nearest=true
        dst.write(0,0,src.width,src.height,src.read(0,0,src.width,src.height))
        dst.apply()
        textureReady=true
    end
    return PIXEL
end

local function gaussian()
    return math.sqrt(-2*math.log(max(rnd(),1e-12)))*math.cos(2*math.pi*rnd())
end

local function launch(P,noise)
    local yaw=math.rad(P.yaw)
    local x,y,z=P.eye()
    x,y,z=x+.16*math.cos(yaw),y-.1,z-.16*math.sin(yaw)
    local dx,dy,dz=P.lookDir()
    local len=math.sqrt(dx*dx+dy*dy+dz*dz)
    local function component(v) return (v/len+.0075*noise())*SPEED end
    return {x=x,y=y,z=z,px=x,py=y,pz=z,vx=component(dx),vy=component(dy),vz=component(dz),age=0}
end

local function remove(i)
    RemoveBillboard(items[i].visual)
    items[i]=items[#items]
    items[#items]=nil
end

function S.clear()
    for i=#items,1,-1 do remove(i) end
    acc=0
    Pf.clear("snowballPoof")
    Pf.clear("snowballBubble")
end

function S.fire(P)
    local q=launch(P,gaussian)
    local tex=pixels()
    if #items>=512 then
        local i=1
        for j=2,#items do if items[j].age>items[i].age then i=j end end
        remove(i)
    end
    q.visual=AddBillboard(Vec3(q.x,q.y+.125,q.z),Vec2(.5,.5),tex)
    items[#items+1]=q
    S.stats.thrown=S.stats.thrown+1
    Snd.play3d("assets/sounds/random/bow.ogg",Vec3(P.pos.x,P.pos.y,P.pos.z),.5,.4/(.8+.4*rnd()),"player")
    return true
end

local function axis(o,d,lo,hi,t0,t1)
    if math.abs(d)<1e-10 then
        if o<lo or o>hi then return end
        return t0,t1
    end
    local a,b=(lo-o)/d,(hi-o)/d
    if a>b then a,b=b,a end
    local e,l=max(a,t0),min(b,t1)
    if e>l then return end
    return e,l
end

local function swept(q,x0,y0,z0,x1,y1,z1,best)
    local a,b=axis(q.x,q.vx,x0,x1,0,best)
    if not a then return end
    a,b=axis(q.y,q.vy,y0,y1,a,b)
    if not a then return end
    return (axis(q.z,q.vz,z0,z1,a,b))
end

local function hitBlock(q,best)
    local x,y,z=q.x,q.y,q.z
    local xx,yy,zz=x+q.vx,y+q.vy,z+q.vz
    local first
    for bx=floor(min(x,xx)-RADIUS),floor(max(x,xx)+RADIUS) do
        for by=max(0,floor(min(y,yy))-1),min(W.HEIGHT-1,floor(max(y,yy)+.25)) do
            for bz=floor(min(z,zz)-RADIUS),floor(max(z,zz)+RADIUS) do
                local id=W.get(bx,by,bz)
                if id~=0 and B.drawKind[id]~=4 then
                    local meta=W.meta(bx,by,bz)
                    local function test(box)
                        if not box then return end
                        -- Minkowski expansion for the actual .25 x .25 body;
                        -- its origin is at the bottom center, not the eye.
                        local t=swept(q,bx+box[1]-RADIUS,by+box[2]-.25,bz+box[3]-RADIUS,
                            bx+box[4]+RADIUS,by+box[5],bz+box[6]+RADIUS,best)
                        if t then first,best=t,t end
                    end
                    if Bo.isCompound(id) then
                        for _,box in ipairs(Bo.collision(id,meta,bx,by,bz)) do test(box) end
                    else
                        test(Bo.selected(id,meta,bx,by,bz))
                    end
                end
            end
        end
    end
    return first
end

local function hitEntity(q,P,best)
    local first
    local function test(x,y,z,width,height)
        local r=width*.5+.3
        local t=swept(q,x-r,y-.3,z-r,x+r,y+height+.3,z+r,best)
        if t then first,best=t,t end
    end
    if q.age>=5 then test(P.pos.x,P.pos.y,P.pos.z,P.WIDTH,P.HEIGHT) end
    for _,p in ipairs(Pig.near(q,max(math.abs(q.vx),math.abs(q.vz))+1)) do
        if p.awakeIndex and not p.dead then test(p.x,p.y,p.z,Pig.size(p)) end
    end
    return first
end

local function integrate(q,wet)
    q.px,q.py,q.pz=q.x,q.y,q.z
    q.x,q.y,q.z=q.x+q.vx,q.y+q.vy,q.z+q.vz
    local k=wet and .8 or .99
    q.vx,q.vy,q.vz=q.vx*k,q.vy*k-GRAVITY,q.vz*k
end

local chips={5,6,9,10}
local function burst(x,y,z)
    local particles={}
    for i=1,8 do
        particles[i]={x=x,y=y,z=z,vx=(rnd()-.5)*.16,vy=.035+rnd()*.10,vz=(rnd()-.5)*.16,
            life=6+rnd()*10,size=.035+rnd()*.04,frame=chips[rnd(4)]}
    end
    S.stats.puffs=S.stats.puffs+Pf.spawn("snowballPoof",particles)
end

local function step(P)
    for i=#items,1,-1 do
        local q=items[i]
        q.age=q.age+1
        local block=hitBlock(q,1)
        local entity=hitEntity(q,P,block or 1)
        local t=entity or block
        if t then
            -- Hit position is exact; nudge puffs just outside the struck surface.
            t=max(0,t-.002)
            burst(q.x+t*q.vx,q.y+t*q.vy+.08,q.z+t*q.vz)
            S.stats.hit=S.stats.hit+1
            remove(i)
        else
            -- EntityThrowable applies water drag at the destination,
            -- after the swept collision check (no swimmer current impulse).
            local x,y,z=q.x+q.vx,q.y+q.vy,q.z+q.vz
            local wet=Fi.sample(x-RADIUS,y,z-RADIUS,x+RADIUS,y+2*RADIUS,z+RADIUS,false)
            integrate(q,wet)
            if wet then
                local bubbles={}
                for j=1,4 do
                    bubbles[j]={x=q.x-q.vx*.25+(rnd()-.5)*.08,y=q.y-q.vy*.25+.10,
                        z=q.z-q.vz*.25+(rnd()-.5)*.08,vy=.025,life=8,size=.045}
                end
                Pf.spawn("snowballBubble",bubbles)
            end
            local c=W.chunk(floor(q.x)//16,floor(q.z)//16)
            if q.age>=1200 or q.y<-10 or not (c and c.generated) then remove(i) end
        end
    end
end

local function advance(elapsed,dt,fn)
    elapsed=elapsed+min(dt,.25)
    while elapsed+1e-9>=TICK do
        elapsed=elapsed-TICK
        fn()
    end
    return max(0,elapsed)
end

function S.update(dt,P)
    if #items==0 then acc=0;return end
    if not require("coop").guest() then acc=advance(acc,dt,function() step(P) end) else acc=acc+dt end
    local f=require("coop").guest() and math.min(1,acc/.2) or acc/TICK
    for _,q in ipairs(items) do
        local x,y,z=q.px+(q.x-q.px)*f,q.py+(q.y-q.py)*f,q.pz+(q.z-q.pz)*f
        SetBillboardPosition(q.visual,Vec3(x,y+.125,z))
        local r,g,b=Light.at(Light.levels(x,y+.125,z))
        if r~=q.r or g~=q.g or b~=q.b then
            SetBillboardTint(q.visual,Vec4(r,g,b,1))
            q.r,q.g,q.b=r,g,b
        end
    end
end
function S.count() return #items end

function S.selfCheck(P)
    local function near(a,b) return math.abs(a-b)<1e-8 end
    local noNoise=function() return 0 end
    local fps=true
    for _,hz in ipairs({20,60,144}) do
        local a={x=0,y=10,z=0,vx=1.5,vy=0,vz=0}
        local carry,ticks=0,0
        for _=1,hz do carry=advance(carry,1/hz,function() integrate(a,false);ticks=ticks+1 end) end
        fps=fps and ticks==20 and near(a.x,1.5*(1-.99^20)/.01) and near(a.vy,-.03*(1-.99^20)/.01)
    end
    local water={x=0,y=0,z=0,vx=1.5,vy=.3,vz=0};integrate(water,true)
    local wet=near(water.vx,1.2) and near(water.vy,.21)
    local p={yaw=0,eye=function()return 1,10,2 end,lookDir=function()return 0,0,-1 end}
    local e=launch(p,noNoise)
    local orig=near(e.x,1.16) and near(e.y,9.9) and near(e.z,2) and near(e.vz,-1.5)
    local u=launch(p,function()return 1 end)
    local spread=near(u.vx,.01125) and near(u.vy,.01125) and near(u.vz,-1.48875)
    local x,z=floor(P.pos.x)+5,floor(P.pos.z)+5
    local y=math.min(W.HEIGHT-3,math.max(98,floor(P.pos.y)+8))
    local id,meta=W.get(x,y,z),W.meta(x,y,z)
    W.setId(x,y,z,B.byName.stone_slab.id)
    local hit=hitBlock({x=x-1,y=y+.18,z=z+.5,vx=2.8,vy=0,vz=0},1)
    local clear=hitBlock({x=x-1,y=y+.72,z=z+.5,vx=2.8,vy=0,vz=0},1)
    W.setId(x,y,z,B.byName.trapdoor.id);W.setMeta(x,y,z,4)
    local thin=hitBlock({x=x+.5,y=y+.5,z=z-1,vx=0,vy=0,vz=3},1)
    W.setId(x,y,z,id);W.setMeta(x,y,z,meta)
    local recipe=require("crafting").match({{id=B.byName.snowball.id},{id=B.byName.snowball.id},
        {id=B.byName.snowball.id},{id=B.byName.snowball.id}},{size=2})
    local craft=recipe and recipe.out==B.byName.snow.id and recipe.n==1 and B.maxStack(B.byName.snowball.id)==64
    local ok=fps and wet and orig and spread and hit and thin and not clear and craft
    return string.format("SNOWBALLCHECK: %s fps=%s water=%s offset=%s spread=%s sweep=%s trapdoor=%s clear=%s craft=%s",
        ok and "PASS" or "FAIL",tostring(fps),tostring(wet),tostring(orig),tostring(spread),tostring(hit),tostring(thin),
        tostring(not clear),tostring(craft))
end

local netSerial=0
function S.netState()
    local out={}
    for _,q in ipairs(items) do
        if not q.networkId then netSerial=netSerial+1;q.networkId=netSerial end
        out[#out+1]={id=q.networkId,x=q.x,y=q.y,z=q.z,age=q.age}
    end
    return out
end
function S.netSync(states,keep)
    local byId,seen={},{}
    for _,q in ipairs(items) do if q.networkId then byId[q.networkId]=q end end
    for _,d in ipairs(states) do
        local q=byId[d.id]
        if not q then
            q={networkId=d.id,x=d.x,y=d.y,z=d.z,visual=AddBillboard(Vec3(d.x,d.y+.125,d.z),Vec2(.5,.5),pixels())}
            items[#items+1]=q
        end
        q.px,q.py,q.pz=q.x,q.y,q.z;q.x,q.y,q.z,q.age=d.x,d.y,d.z,d.age;seen[q]=true
    end
    for i=#items,1,-1 do if not keep and not seen[items[i]] then remove(i) end end
    acc=0
end
function S.netRemove(id)
    -- Preserve live objects without reapplying serialized fields.
    local target
    for _,e in ipairs(items) do if e.networkId==id then target=e;break end end
    if not target then return end
    for i=#items,1,-1 do if items[i]==target then remove(i);break end end
end
return S
