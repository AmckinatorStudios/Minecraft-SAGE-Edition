local B,W=require "blocks",require "world"
local Q={}
function Q.check(P)
    local A,I,Anim,H,S=require "interact",require "inventory",require "anim",require "hud",require "snowballs"
    local Menu=require "menu"
    local i,k=I.selected,I.OFFHAND
    local saved={I.slots[i],I.slots[k],H.food,H.saturation,A.openFurnace,A.openTable}
    local x,z=math.floor(P.pos.x)+5,math.floor(P.pos.z)+5
    local y=math.min(W.HEIGHT-5,math.max(108,math.floor(P.pos.y)+12))
    local stone,torch,ball,bread,furn=B.byName.stone.id,B.byName.torch.id,B.byName.snowball.id,B.byName.bread.id,B.byName.furnace.id
    local cells={}
    local function put(dy,id)
        local yy=y+dy
        cells[#cells+1]={x,yy,z,W.get(x,yy,z),W.meta(x,yy,z)}
        if W.get(x,yy,z)~=id then assert(A.setBlock(x,yy,z,id),"offhand fixture") end
    end
    local count=0
    local function checked(v,label) assert(v,label);count=count+1 end
    local ok,err=pcall(function()
        I.slots[i],I.slots[k]={id=stone,n=2},nil
        I.swapOffhand()
        checked(I.current()==nil and I.current("off").n==2,"swap to empty")
        I.slots[i]={id=ball,n=4}
        I.swapOffhand()
        checked(I.current().id==stone and I.current("off").n==4,"swap full")
        local s=I.serialize()
        local d=I.decode(s)
        checked(d[k].id==ball and d[k].n==4 and I.decode({["1"]=s[tostring(i)]})[k]==nil,"new and old save data")
        checked(Menu.validOffHandKey("G") and Menu.validOffHandKey("F") and not Menu.validOffHandKey("Q"),"binding conflicts")
        put(0,stone);put(1,0);put(2,0)
        local t={id=stone,x=x,y=y,z=z,nx=0,ny=1,nz=0,dist=1,hx=x+.5,hy=y+1,hz=z+.5}
        I.slots[i],I.slots[k]={id=B.byName.stick.id,n=2},{id=torch,n=2}
        checked(A.rightClick(t,nil,true)=="off" and W.get(x,y+1,z)==torch
            and I.current().n==2 and I.current("off").n==1,"off torch only")
        put(1,0)
        I.slots[i],I.slots[k]={id=stone,n=1},{id=torch,n=2}
        checked(A.rightClick(t,nil,true)=="main" and W.get(x,y+1,z)==stone
            and not I.current() and I.current("off").n==2,"main block priority")
        put(1,0)
        checked(A.rightClick(t,nil,false,"main")==nil and W.get(x,y+1,z)==0 and I.current("off").n==2,"hold cannot fall through")
        I.slots[i],I.slots[k]={id=ball,n=2},{id=ball,n=2}
        local old=S.count()
        checked(A.rightClick(nil,nil,true)=="main" and S.count()==old+1 and I.current().n==1 and I.current("off").n==2,"main snowball priority")
        checked(not A.rightClick(nil,nil,false,"main") and S.count()==old+1,"no held snowball spam")
        I.slots[i]=nil
        checked(A.rightClick(nil,nil,true)=="off" and S.count()==old+2 and I.current("off").n==1,"off snowball")
        put(0,furn)
        t.id=furn
        checked(A.rightClick(t,nil,true)=="block" and A.openFurnace.x==x and S.count()==old+2
            and I.current("off").n==1,"furnace priority")
        I.slots[i],I.slots[k]={id=B.byName.stick.id,n=1},{id=bread,n=2}
        H.food,H.saturation=8,0
        checked(A.rightClick(nil,nil,true)=="off" and Anim.offUse and not Anim.use,"off food starts")
        for _=1,31 do Anim.tickOff(I.current("off")) end
        checked(H.food==8 and I.current("off").n==2,"food not consumed early")
        Anim.tickOff(I.current("off"))
        checked(H.food==13 and I.current("off").n==1 and I.current().n==1,"off food consumed")
        I.slots[k]={id=B.byName.potion.id,n=1}
        checked(A.rightClick(nil,nil,true)=="off","off drink starts")
        for _=1,32 do Anim.tickOff(I.current("off")) end
        checked(I.current("off").id==B.byName.glass_bottle.id,"off replacement bottle")
        I.slots[i],I.slots[k]={id=B.byName.arrow.id,n=1},{id=B.byName.bow.id,n=1,wear=0}
        checked(A.rightClick(nil,nil,true)=="off" and Anim.offUse.action=="bow","off bow")
        A.cancelHandUse()
        checked(not Anim.offUse and not Anim.use and I.current().n==1,"cancel on swap")
        for _=1,7 do Anim.tickOff(I.current("off")) end
        local eq,id=Anim.offPose(1)
        checked(eq==1 and id==B.byName.bow.id,"off equip")
        I.slots[k]={id=torch,n=1}
        Anim.tickOff(I.current("off"))
        eq,id=Anim.offPose(1)
        checked(math.abs(eq-.6)<1e-7 and id==B.byName.bow.id,"equip clamp")
        Anim.tickOff(I.current("off"));Anim.tickOff(I.current("off"))
        eq,id=Anim.offPose(1)
        checked(eq<.1 and id==torch,"equip swap threshold")
        local main=Anim.swingProgress()
        Anim.swingItem("off");Anim.tickOff(I.current("off"));Anim.tickOff(I.current("off"))
        local _,_,swing=Anim.offPose(1)
        checked(swing>0 and Anim.swingProgress()==main,"independent swing")
    end)
    A.cancelHandUse()
    S.clear()
    for j=#cells,1,-1 do local v=cells[j];if W.get(v[1],v[2],v[3])~=v[4] then A.setBlock(table.unpack(v)) end end
    I.slots[i],I.slots[k],H.food,H.saturation,A.openFurnace,A.openTable=table.unpack(saved,1,6)
    assert(ok,err)
    return "OFFHANDCHECK: PASS "..count.." swap, saves, F binding, priority, placement, throw, food, drink, equip, swing"
end
return Q
