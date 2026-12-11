local D,B,W=require "drops",require "blocks",require "world"
local Q={}
local function near(a,b) return math.abs(a-b)<1e-7 end
function Q.check(p)
    local A,Inv,H=require "interact",require "inventory",require "hand"
    local saved=D.serialize()
    local picked=A.stats.picked
    local x,z=math.floor(p.pos.x),math.floor(p.pos.z)
    local y=math.min(W.HEIGHT-4,math.max(108,math.floor(p.pos.y)+15))
    local old={}
    local function set(dx,dy,dz,id)
        local xx,yy,zz=x+dx,y+dy,z+dz
        old[#old+1]={xx,yy,zz,W.get(xx,yy,zz),W.meta(xx,yy,zz)}
        if W.get(xx,yy,zz)~=id then assert(A.setBlock(xx,yy,zz,id),"fixture edit") end
    end
    D.clear()
    local ok,err=pcall(function()
        local stone,bar,ice,apple=B.byName.stone.id,B.byName.iron_bars.id,B.byName.ice.id,B.byName.apple.id
        for i=-1,6 do for k=-1,1 do set(i,-1,k,i==4 and ice or stone) end end
        set(2,0,0,bar);set(2,0,-1,stone);set(2,0,1,stone)
        local arm=H.armMesh(true)
        assert(arm.vertices==24,"Steve legacy arm")
        local dx,dy,dz=D.throwVelocity(0,0,-1,function() return .5 end)
        assert(near(dx,-.2) and near(dy,2) and near(dz,-6),"throw velocity")
        local q=D.throwFromPlayer(apple,1)
        local ex,ey,ez=p.eye()
        assert(q.delay==40 and near(q.x,ex) and near(q.y,ey-.3) and near(q.z,ez),"throw origin")
        D.remove(q)
        local e=D.spawn(apple,1,x+.5,y+.6,z+.5,40,0,0)
        D.physicsTick(e)
        assert(near(e.x,x+2+7/16-.125) and e.vx==0,"pane tunnel")
        D.remove(e)
        local onStone=D.spawn(apple,1,x+.5,y+.125,z+.5,1,0,0)
        local onIce=D.spawn(apple,1,x+4.5,y+.125,z+.5,1,0,0)
        D.physicsTick(onStone);D.physicsTick(onIce)
        assert(near(onStone.vx,.588) and near(onIce.vx,.9604) and near(onIce.vy,.392),"ice/friction")
        D.remove(onStone);D.remove(onIce)
        local cross=D.spawn(apple,1,x+.5,y+3,z+.5,0,0,0)
        D.physicsTick(cross)
        assert(near(cross.y,y+2.96) and near(cross.vy,-.784),"gravity/drag")
        D.remove(cross)
        local a=D.spawn(apple,2,x+.5,y+.125,z+.5,0,0,0)
        local b=D.spawn(apple,3,x+.54,y+.125,z+.54,0,0,0)
        b.delay,b.ticks=35,25
        local distant={pos=Vec3(x-20,y,z),WIDTH=.6,HEIGHT=1.8}
        D.tick(distant,{add=function() error("magnet") end})
        assert(D.count()==1 and a.index==nil and b.n==5 and b.delay>=34 and b.ticks<=2,"merge, delay and age")
        local nearPlayer={pos=Vec3(x+.5,y,z+.5),WIDTH=.6,HEIGHT=1.8}
        for _=1,39 do D.tick(nearPlayer,{add=function(_,n) return n end}) end
        assert(b.index and b.n==5 and near(b.x,x+.54),"full inventory / magnet")
        local got=0
        D.tick(nearPlayer,{add=function(_,n) got=got+3;return n-3 end})
        assert(b.n==2 and got==3,"partial inventory transfer")
        D.tick(nearPlayer,{add=function(_,n) got=got+n;return 0 end})
        assert(got==5 and not b.index,"one pickup")
        local life=D.spawn(apple,1,x+.5,y+.125,z+.5,0,0,0)
        life.ticks=5999
        D.tick(distant,{})
        assert(not life.index,"despawn tick")
        local prev=D.spawn(apple,4,x+.5,y+.125,z+.5,0,0,0)
        prev.delay,prev.ticks=17,95
        local snap=D.serialize()
        D.load(snap)
        local nextState=D.serialize()[1]
        assert(nextState.delay==17 and nextState.ticks==95 and nextState.phase==prev.phase,"persist item clock")
        assert(D.stackCopies(41)==5 and near(D.pickupT(1.5),.25),"render math")
        local bob,rot=D.motion(20,0)
        assert(near(bob,math.sin(2)*.1+.1) and near(rot,180/math.pi),"bob math")
    end)
    for i=#old,1,-1 do local v=old[i];if W.get(v[1],v[2],v[3])~=v[4] then A.setBlock(table.unpack(v)) end end
    D.load(saved);A.stats.picked=picked
    assert(ok,err)
    return "DROPHANDCHECK: PASS legacy arm, forward throw, 0.25 sweep, ice, ticks, merge, pickup, no magnet, saves"
end
function Q.iceMesh(p)
    local W,B=require "world",require "blocks"
    local A,M=require "interact",require "mesher"
    local cx,cz=math.floor(p.pos.x)//16,math.floor(p.pos.z)//16
    local x,z=cx*16+7,cz*16+7
    local y=math.min(220,math.max(112,math.ceil(p.pos.y)+28))
    local ice,water=B.byName.ice.id,B.byName.water.id
    local old={}
    local function put(dx,dz,id)
        local xx,zz=x+dx,z+dz
        old[#old+1]={xx,y,zz,W.get(xx,y,zz),W.meta(xx,y,zz)}
        assert(A.setBlock(xx,y,zz,id),"ice fixture")
    end
    local ok,err=pcall(function()
        put(0,0,ice);put(1,0,ice);put(0,1,water)
        local _,waterMesh,iceMesh=M.build(cx,y//16,cz)
        local tops,seams,lip,under,lipBottom=0,0,0,0,0
        local fluid=require "fluid"
        local Y,Z=y%16,z%16
        for i=1,iceMesh.n,4 do
            local j=(i-1)*3
            local px,py,pz=iceMesh.position[j+1],iceMesh.position[j+2],iceMesh.position[j+3]
            local nx,ny,nz=iceMesh.normal[j+1],iceMesh.normal[j+2],iceMesh.normal[j+3]
            if px>=7 and px<=9 and pz>=Z and pz<=Z+1 and py>=Y and py<=Y+1 then
                if ny>.1 and py==Y+1 then tops=tops+1 end
                if math.abs(nx)>.1 and px==8 then seams=seams+1 end
                if nz>.1 and pz==Z+1 and px==7 then
                    lip=lip+1
                    for k=0,3 do
                        local vx=iceMesh.position[j+3*k+1]+cx*16
                        local vy=iceMesh.position[j+3*k+2]
                        local expected=Y+fluid.cornerHeight(vx,y,z+1)
                        if vy<expected-1e-6 then under=under+1 end
                        if math.abs(vy-expected)<1e-6 then lipBottom=lipBottom+1 end
                    end
                end
            end
        end
        assert(tops==2 and seams==0 and lip==1 and under==0 and lipBottom==2 and waterMesh.n>0,"ice faces or submerged seam")
    end)
    for i=#old,1,-1 do A.setBlock(table.unpack(old[i])) end
    assert(ok,err)
    return "ICEMESHCHECK: PASS face culling, water lip, separate translucent mesh"
end
return Q
