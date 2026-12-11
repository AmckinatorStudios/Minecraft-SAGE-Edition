local W,B,P,Act,Inv,Torch=require "world",require "blocks",require "player",
    require "interact",require "inventory",require "torch"
local Q={}
function Q.check()
    local x,z=math.floor(P.pos.x)//16*16+8,math.floor(P.pos.z)//16*16+8
    local y=W.HEIGHT-16
    local torch,stone=B.byName.torch.id,B.byName.stone.id
    local Drops,Anim,C=require("drops"),require("anim"),require("chunks")
    local inv,chosen,creative,spawn,swing=Inv.slots,Inv.selected,Act.creative,Drops.spawn,Anim.swingItem
    local kept={}
    local function keep(a,b,c) kept[#kept+1]={a,b,c,W.get(a,b,c),W.meta(a,b,c)} end
    keep(x,y,z);keep(x,y+1,z);keep(x-1,y-1,z)
    local count,last=0,nil
    local ok,why=pcall(function()
        Drops.spawn=function(id,n,...)
            if id==torch then count=count+n end
        end
        Anim.swingItem=function(hand) last=hand end
        Inv.selected,Act.creative=1,false
        assert(Act.setBlock(x,y+1,z,0) and Act.setBlock(x-1,y-1,z,stone),"fixture chunk unloaded")
        local function rayTop() return P.raycastGrid(5,x+.5,y+4,z+.5,0,-1,0) end
        local function raySide() return P.raycastGrid(2,x-1.5,y+.75,z+.5,1,0,0) end
        for i,w in ipairs(B.fenceWoods) do
            local id=B.byName[w[1].."_fence"].id
            local hand=i%2==1 and "main" or "off"
            assert(Act.setBlock(x,y,z,id),"fence fixture")
            Inv.slots={}
            Inv.setHand(hand,{id=torch,n=2})
            local side=raySide()
            assert(side and side.id==id and side.ny==0,"fence side must be targetable")
            assert(not Act.rightClick(side,nil,true),"side click cannot attach; adjacent ground exists")
            assert(Inv.current(hand).n==2,"side click consumed torch")
            local top=rayTop()
            assert(top and top.id==id and top.ny==1 and math.abs(top.dist-3)<1e-9,"pick must use 1 block visual height")
            assert(Act.rightClick(top,nil,true)==hand and last==hand,"place via "..hand)
            assert(Inv.current(hand).n==1 and W.get(x,y+1,z)==torch and W.meta(x,y+1,z)==Torch.FLOOR,
                "centered and upright")
            assert(B.emit[torch]==14 and W.blockLight(x,y+1,z)==14 and W.blockLight(x+1,y+1,z)==13,"torch emission")
            local idx=(x&15)+(z&15)*16+(y+1)*256
            local saved=C.edits[W.ckey(x//16,z//16)][idx]
            assert((saved&1023)==torch and ((saved>>10)&15)==Torch.FLOOR,"retained world edit with upright metadata")
            assert(Act.setBlock(x,y,z,0) and W.get(x,y+1,z)==0 and W.blockLight(x,y+1,z)==0
                and count==i,"retire torch with one drop and remove its light")
        end
        local gate=B.byName.oak_fence_gate.id
        assert(Act.setBlock(x,y,z,gate),"gate fixture")
        assert(not Torch.supported(x,y+1,z,Torch.FLOOR),"gate is not a fence post")
    end)
    Inv.slots,Inv.selected,Act.creative,Drops.spawn,Anim.swingItem=inv,chosen,creative,spawn,swing
    for i=#kept,1,-1 do Act.setBlock(table.unpack(kept[i])) end
    assert(ok,why)
    return "TORCHFENCECHECK: PASS six woods, both hands, true top, side rejected, light 14, persisted meta, one drop, gate rejected"
end
return Q
