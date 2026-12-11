-- Isolated fixture used by --gencheck; no player/world changes persist.
local B,W,P,Inv,Act=require "blocks",require "world",require "player",require "inventory",require "interact"
local Test={}
function Test.check()
    local x,z=math.floor(P.pos.x)//16*16+6,math.floor(P.pos.z)//16*16+6
    local y=W.HEIGHT-6
    local water,empty,full,stone,iron=B.byName.water.id,B.byName.bucket.id,B.byName.water_bucket.id,
        B.byName.stone.id,B.byName.iron_ingot.id
    local Drops,Anim=require("drops"),require("anim")
    local oldEye,oldLook,oldSlots,oldSelected,oldCreative,oldDrop,oldSwing=
        P.eye,P.lookDir,Inv.slots,Inv.selected,Act.creative,Drops.throwFromPlayer,Anim.swingItem
    local previous={}
    for i=0,3 do previous[i]={W.get(x+i,y,z),W.meta(x+i,y,z)} end
    local cast=function(source) return P.raycastGrid(Act.REACH,x+.5,y+.5,z+.5,1,0,0,source) end
    local function press() return Act.rightClick(cast(false),nil,true,nil) end
    local function change(i,id,meta) assert(Act.setBlock(x+i,y,z,id,meta),"fixture chunk not loaded") end
    local swing,dropId,dropN
    local ok,why=pcall(function()
        local recipe=require("crafting").match({[1]={id=iron},[3]={id=iron},[5]={id=iron}},{size=3})
        assert(recipe and recipe.out==empty and recipe.n==1 and B.maxStack(empty)==16 and B.maxStack(full)==1,
            "bucket recipe/stack caps")
        assert(not require("crafting").match({[1]={id=iron},[2]={id=iron},[4]={id=iron}},{size=2}),"recipe fits 2x2")
        change(0,0);change(1,water,3);change(2,water,0);change(3,stone)
        P.eye=function() return x+.5,y+.5,z+.5 end
        P.lookDir=function() return 1,0,0 end
        Anim.swingItem=function(hand) swing=hand end
        Drops.throwFromPlayer=function(id,n) dropId,dropN=id,n end
        Inv.selected,Inv.slots,Act.creative=1,{},false
        Inv.setHand("main",{id=empty,n=1})
        Inv.setHand("off",{id=full,n=1})
        assert(cast(false).id==stone and cast(true).x==x+2,"source ray distinguishes flowing water, ordinary ray ignores both")
        assert(press()=="main" and swing=="main" and Inv.current().id==full and W.get(x+2,y,z)==0
            and W.get(x+1,y,z)==water and Inv.current("off").id==full,"main takes source only")
        assert(not Act.rightClick(cast(false),nil,false,"main") and W.get(x+2,y,z)==0,"hold cannot pour back")
        assert(press()=="main" and Inv.current().id==empty and W.get(x+2,y,z)==water and W.meta(x+2,y,z)==0,
            "filled main places against solid")
        change(2,water,7)
        Inv.setHand("off",nil)
        assert(not press() and Inv.current().id==empty and W.meta(x+2,y,z)==7,"flow cannot be collected")
        change(1,stone);change(2,water,0)
        assert(not press() and W.get(x+2,y,z)==water,"wall occludes source")
        change(1,water,3)
        Inv.setHand("main",{id=B.byName.stick.id,n=1})
        Inv.setHand("off",{id=empty,n=2})
        assert(press()=="off" and swing=="off" and Inv.current("off").id==empty and Inv.current("off").n==1
            and Inv.count(full)==1 and W.get(x+2,y,z)==0,"stacked offhand gives filled bucket to inventory")
        if Inv.slots[2] then Inv.slots[2]=nil end
        for i=2,Inv.SIZE do Inv.slots[i]={id=stone,n=64} end
        Inv.setHand("off",{id=empty,n=2})
        change(2,water,0)
        assert(press()=="off" and dropId==full and dropN==1 and Inv.current("off").n==1 and W.get(x+2,y,z)==0,
            "full inventory drops one filled bucket")
        Inv.setHand("off",{id=full,n=1})
        Act.creative=true
        assert(press()=="off" and Inv.current("off").id==full and W.get(x+2,y,z)==water,"creative pour keeps full")
        Inv.setHand("off",{id=empty,n=1})
        assert(press()=="off" and Inv.current("off").id==empty and W.get(x+2,y,z)==0,"creative scoop keeps empty")
        change(2,water,5)
        Inv.setHand("off",{id=full,n=1})
        Act.creative=false
        assert(press()=="off" and Inv.current("off").id==empty and W.meta(x+2,y,z)==0,"pour upgrades existing flow")
        change(1,0);change(2,0);change(3,0)
        Inv.setHand("off",{id=full,n=1})
        assert(not press() and Inv.current("off").id==full,"miss cannot consume full bucket")
    end)
    P.eye,P.lookDir,Inv.slots,Inv.selected,Act.creative,Drops.throwFromPlayer,Anim.swingItem=
        oldEye,oldLook,oldSlots,oldSelected,oldCreative,oldDrop,oldSwing
    for i=0,3 do Act.setBlock(x+i,y,z,table.unpack(previous[i])) end
    assert(ok,why)
    return "BUCKETCHECK: PASS recipe, stack limits, source/flow rays, wall occlusion, both hands, held click, stock/full inventory, creative, miss"
end
return Test
