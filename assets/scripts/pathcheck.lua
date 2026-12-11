-- Executable regression for the actual offhand/placement, block and data APIs.
local W,B,Inv,P,Act=require"world",require"blocks",require"inventory",require"player",require"interact"
local M,Bo,A,Anim,Snd,C=require"mesher",require"bounds",require"atlas",require"anim",require"sounds",require"chunks"
local T={}

function T.check()
    local grass,path,dirt,stone,torch=B.byName.grass.id,B.byName.grass_path.id,B.byName.dirt.id,B.byName.stone.id,B.byName.torch.id
    local x,y,z=math.floor(P.pos.x)//16*16+10,W.HEIGHT-9,math.floor(P.pos.z)//16*16+10
    local snap={}
    for h=0,1 do snap[h]={W.get(x,y+h,z),W.meta(x,y+h,z)} end
    local slots,selected,creative,swing,play=Inv.slots,Inv.selected,Act.creative,Anim.swingItem,Snd.play3d
    local sounds,lastHand,n=0,nil,0
    local function check(q,d) assert(q,d); n=n+1 end
    local function change(h,id,meta) assert(Act.setBlock(x,y+h,z,id,meta),"fixture not loaded") end
    local function hit(ny)
        return {x=x,y=y,z=z,id=W.get(x,y,z),nx=ny==0 and 1 or 0,ny=ny,nz=0,dist=1}
    end
    local function press(ny,edge)
        return Act.rightClick(hit(ny),nil,edge~=false)
    end
    local shovels={}
    for _,d in ipairs(B.itemList) do
        if d.tool=="shovel" and d.uses then shovels[#shovels+1]=d.id end
    end
    local ok,why=pcall(function()
        Snd.play3d=function(p)
            check(p:match("item/shovel/flatten[1-4]%.ogg$"),"picked original flatten variant")
            sounds=sounds+1
        end
        Anim.swingItem=function(hand) lastHand=hand end
        Inv.slots,Inv.selected,Act.creative={},1,false
        change(1,0)
        for _,id in ipairs(shovels) do
            change(0,grass)
            Inv.setHand("main",{id=id,n=1,wear=0})
            check(press(1)=="main" and lastHand=="main" and Inv.current().wear==1 and W.get(x,y,z)==path,"main shovel")
            check(not press(1) and Inv.current().wear==1,"already flattened")
        end
        Inv.setHand("main",nil)
        local id=shovels[1]
        Inv.setHand("off",{id=id,n=1,wear=1})
        change(0,grass)
        check(not press(-1) and Inv.current("off").wear==1,"bottom cannot flatten")
        -- Simulate a block from a non-solid material: it still prevents flattening
        -- as flattening specifically requires air.
        change(1,torch,5)
        check(not press(1) and W.get(x,y,z)==grass and Inv.current("off").wear==1,"non-air above grass disallows flatten")
        change(1,0)
        check(not press(0,false) and W.get(x,y,z)==grass,"holding cannot flatten again")
        check(press(0)=="off" and lastHand=="off" and Inv.current("off").wear==2,"side click uses offhand")
        change(1,torch,5)
        check(W.get(x,y,z)==path,"non-solid material preserves path")
        change(1,stone)
        check(W.get(x,y,z)==dirt,"solid covering block returns path to dirt")
        check(B.materialIsSolid(B.byName.trapdoor.id) and B.materialIsSolid(B.byName.door_wood.id)
            and not B.materialIsSolid(B.byName.snow_layer.id),"material solidity is distinct from model collision")
        change(1,0);change(0,grass)
        Act.creative=true
        check(press(1)=="off" and Inv.current("off").wear==2,"creative retains durability")
        change(0,grass)
        Act.creative=false
        Inv.setHand("off",{id=id,n=1,wear=B.byId[id].uses-1})
        check(press(1)=="off" and not Inv.current("off"),"last use breaks shovel once")
        check(sounds==#shovels+3,"one flatten sound per successful use")
        check(Act.harvestDrop(path,.5)==dirt,"dirt drop")
        local box=Bo.selected(path,0,x,y,z)
        check(box[5]==15/16 and Bo.collision(path,0,x,y,z)[1][5]==15/16,"selection and collision height")
        check(not P.collides(x+.5,y+15/16,z+.5) and P.collides(x+.5,y+.9,z+.5),"collision starts at exact top")
        local ray=P.raycastGrid(2,x+.5,y+1.5,z+.5,0,-1,0)
        check(ray and ray.id==path and ray.ny==1 and math.abs(ray.hy-y-15/16)<1e-6,"ray hits lowered surface")
        local faces=B.faceNames(B.byId[path])
        check(faces.top=="grass_path_top" and faces.side=="grass_path_side" and faces.bottom=="dirt","texture names no biome tint")
        local t=M.single(path,0,0)
        local u,v,k=A.tileOrigin(0)
        check(#t.index==36 and t.position[2]==15/16,"six faces and 15/16 top")
        for i=1,24 do
            local h=t.position[(i-1)*3+2]
            local uv=(t.uv[i*2]-v)/k
            if i>8 then check(math.abs(uv-h)<1e-6,"side UV crops precisely one pixel")
            else check(math.abs(uv)<1e-6 or math.abs(uv-1)<1e-6,"full UV on top and bottom") end
        end
        local ck,idx=W.ckey(x//16,z//16),(x%16)+(z%16)*16+y*256
        local encoded=C.edits[ck][idx]
        check(encoded==path and B.byId[encoded&1023].name=="grass_path","persisted stable block ID")
    end)
    Snd.play3d,Anim.swingItem,Inv.slots,Inv.selected,Act.creative=play,swing,slots,selected,creative
    for h=1,0,-1 do Act.setBlock(x,y+h,z,table.unpack(snap[h])) end
    assert(ok,why)
    return string.format("PATHCHECK: PASS %d assertions; all shovels, both hands, survival/creative, cover, ray/UV, dirt drop, save edit ID",n)
end
return T
