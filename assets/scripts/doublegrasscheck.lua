local W,B,Inv,P,Act=require"world",require"blocks",require"inventory",require"player",require"interact"
local D,Bo,C=require"doublegrass",require"bounds",require"chunks"
local Q={}
function Q.check()
    local DG,GRASS,STONE=D.ID,B.byName.grass.id,B.byName.stone.id
    local SHEARS,TALL,WHEAT=B.byName.shears.id,B.byName.tallgrass.id,B.byName.wheat_seeds.id
    local x,y,z=math.floor(P.pos.x)//16*16+8,W.HEIGHT-17,math.floor(P.pos.z)//16*16+8
    local snap={}
    for dy=-1,1 do snap[dy]={W.get(x,y+dy,z),W.meta(x,y+dy,z)} end
    local ck=W.ckey(x//16,z//16)
    local editBefore=C.edits[ck]
    local edits={}
    for k,v in pairs(editBefore or {}) do edits[k]=v end
    C.edits[ck]=edits
    local slots,selected,off,creative=Inv.slots,Inv.selected,Inv.current("off"),Act.creative
    local drops,pt,hud,snd=require"drops",require"particles",require"hud",require"sounds"
    local spawn,destroy,exhaustion,dig,random=drops.spawn,pt.destroy,hud.addExhaustion,snd.dig,math.random
    local oldBroken=Act.stats.broken
    local saveGame,loadGame,hasSave=SaveGame,LoadGame,HasSave
    local n,seen=0,{}
    local function check(v,msg) assert(v,msg);n=n+1 end
    local function set(dy,id,meta) assert(Act.setBlock(x,y+dy,z,id,meta),"fixture unloaded") end
    local function add()
        set(-1,GRASS);seen={}
        check(D.place(x,y,z,Act.setBlock),"place pair")
        check(W.get(x,y,z)==DG and W.meta(x,y,z)==0 and W.get(x,y+1,z)==DG and W.meta(x,y+1,z)==8,"paired levels")
    end
    local function breakAt(dy)
        Act.breakBlock({x=x,y=y+dy,z=z,id=DG,meta=dy*8,nx=0,ny=1,nz=0})
    end
    local function absent() return W.get(x,y,z)~=DG and W.get(x,y+1,z)~=DG end
    local ok,why=pcall(function()
        drops.spawn=function(id,count) seen[#seen+1]={id,count} end
        pt.destroy=function() end;hud.addExhaustion=function() end;snd.dig=function() end
        math.random=function(...) local a,b=...;if a==0 and b==7 then return 0 end;return random(...) end
        Inv.slots,Inv.selected,Act.creative={},1,false
        Inv.setHand("off",nil)
        set(1,0);set(0,0)
        set(-1,STONE);check(not D.place(x,y,z,Act.setBlock),"unsupported placement")
        set(-1,GRASS);set(1,STONE)
        check(not D.place(x,y,z,Act.setBlock) and W.get(x,y,z)==0,"blocked top placement atomic")
        set(1,0)
        add()
        check(#Bo.collision(DG,0,x,y,z)==0 and #Bo.collision(DG,8,x,y+1,z)==0,"no collision")
        local ray=P.raycastGrid(3,x+.5,y+1.5,z-1,0,0,1)
        check(ray and ray.id==DG and ray.meta==8,"upper half selectable")
        local index=(x&15)+16*(z&15)+256*y
        check(edits[index]==DG and edits[index+256]==DG|(8<<10),"actual edit encoding")
        local Save=require"save"
        local data
        SaveGame=function(_,v) data=v;return true end
        HasSave=function() return data~=nil end
        LoadGame=function() return data end
        check(Save.write(),"save serialization")
        local decoded=Save.load()
        check(decoded and decoded.edits[ck][index]==DG and decoded.edits[ck][index+256]==DG|(8<<10),"save-load half metadata")
        SaveGame,LoadGame,HasSave=saveGame,loadGame,hasSave
        breakAt(0);breakAt(0) -- stale duplicate request cannot drop again
        check(absent() and #seen==1 and seen[1][1]==WHEAT and seen[1][2]==1,"bottom break drops once")
        add();Inv.setHand("main",{id=SHEARS,n=1,wear=0});breakAt(1)
        check(absent() and #seen==1 and seen[1][1]==TALL and seen[1][2]==2,"top shears one stack of two grass")
        add();Act.creative=true;breakAt(1)
        check(absent() and #seen==0,"creative removes both without drops")
        Act.creative=false;Inv.setHand("main",nil)
        add();set(-1,STONE)
        check(absent() and #seen==1 and seen[1][1]==WHEAT,"support loss drops once")
        add();check(Act.floodCell(x,y+1,z,1),"water replaces upper")
        check(absent() and W.get(x,y+1,z)==11 and #seen==1,"flood upper only one drop")
        set(1,0);add();check(Act.floodCell(x,y,z,1),"water replaces lower")
        check(absent() and W.get(x,y,z)==11 and #seen==1,"flood lower only one drop")
        set(0,0);add();set(1,STONE)
        check(absent() and W.get(x,y+1,z)==STONE,"normal replacement keeps new block")
        set(1,0)
        check(W.setId(x,y+1,z,DG) and W.setMeta(x,y+1,z,D.UPPER),"simulate orphan in loaded edit")
        check(D.repair(x,y+1,z,Act.setBlock) and absent(),"orphan repair")
    end)
    drops.spawn,pt.destroy,hud.addExhaustion,snd.dig,math.random=spawn,destroy,exhaustion,dig,random
    SaveGame,LoadGame,HasSave=saveGame,loadGame,hasSave
    Inv.slots,Inv.selected,Act.creative=slots,selected,creative;Inv.setHand("off",off)
    Act.stats.broken=oldBroken
    for dy=-1,1 do W.setId(x,y+dy,z,snap[dy][1]);W.setMeta(x,y+dy,z,snap[dy][2]) end
    C.edits[ck]=editBefore
    for dy=-1,1 do W.markDirty(x,y+dy,z) end
    assert(ok,why)
    return ("DOUBLEGRASSCHECK: PASS %d assertions; paired selection, mining both halves, one drop, shears, support, flooding, edit roundtrip, orphan repair"):format(n)
end
return Q
