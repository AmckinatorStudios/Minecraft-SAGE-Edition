local B=require "blocks"
local W=require "world"
local F=require "fence"
local Bo=require "bounds"
local M=require "mesher"
local A=require "atlas"
local Act=require "interact"
local C=require "crafting"
local Q={}
local dirs={{-1,0,1},{1,0,2},{0,-1,4},{0,1,8}}
local function verifyQuads(mesh)
    local norm={{0,1,0},{0,-1,0},{1,0,0},{-1,0,0},{0,0,1},{0,0,-1}}
    assert(#mesh.quads>0)
    for _,q in ipairs(mesh.quads) do
        local center={0,0,0}
        local a,b,c=q.pts[1],q.pts[2],q.pts[3]
        local u,v={b[1]-a[1],b[2]-a[2],b[3]-a[3]},{c[1]-b[1],c[2]-b[2],c[3]-b[3]}
        local n=norm[q.face]
        assert(n[1]*(u[2]*v[3]-u[3]*v[2])+n[2]*(u[3]*v[1]-u[1]*v[3])+n[3]*(u[1]*v[2]-u[2]*v[1])>0,"quad winding")
        for i,p in ipairs(q.pts) do
            for j=1,3 do center[j]=center[j]+p[j]/4 end
            assert(q.uv[i][1]>=0 and q.uv[i][1]<=1 and q.uv[i][2]>=0 and q.uv[i][2]<=1,"UV")
        end
        for i=1,3 do center[i]=center[i]+n[i]*.001 end
        for _,box in ipairs(mesh.boxes) do
            assert(not (center[1]>box[1] and center[1]<box[4] and center[2]>box[2] and center[2]<box[5]
                and center[3]>box[3] and center[3]<box[6]),"internal face")
        end
    end
end
function Q.check(P)
    local x,z=(math.floor(P.pos.x)//16)*16+15,(math.floor(P.pos.z)//16)*16+7
    local y=math.min(W.HEIGHT-4,math.max(100,math.floor(P.pos.y)+12))
    local old={}
    local function put(a,b,c,id,meta)
        local k=a..":"..b..":"..c
        if not old[k] then old[k]={a,b,c,W.get(a,b,c),W.meta(a,b,c)} end
        assert(Act.setBlock(a,b,c,id,meta),"fixture could not set block")
    end
    local oak,other,gate=B.byName.oak_fence.id,B.byName.acacia_fence.id,B.byName.dark_oak_fence_gate.id
    local stone,glass,stick=B.byName.stone.id,B.byName.glass.id,B.byName.stick.id
    local yaw=P.yaw
    local Save=require "save"
    local oldSlot=Save.slot
    local ok,err=pcall(function()
        for _,w in ipairs(B.fenceWoods) do
            for j,suffix in ipairs({"_fence","_fence_gate"}) do
                local id=B.byName[w[1]..suffix].id
                local pl=B.byName[w[2]].id
                local side,mid=pl,stick
                if j==2 then side,mid=stick,pl end
                local grid={{id=side},{id=mid},{id=side},{id=side},{id=mid},{id=side}}
                local r=C.match(grid,{size=3})
                assert(r and r.out==id and r.n==(j==1 and 3 or 1),"recipe "..w[1]..suffix)
                assert(M.fenceItem(id).n>40 and require("drops").cubeMesh(id,.25).vertices>40,"held/drop mesh")
            end
        end
        put(x,y,z,oak)
        for m=0,15 do
            for i,d in ipairs(dirs) do
                local id=m&d[3]~=0 and ({other,gate,stone,oak})[i] or 0
                put(x+d[1],y,z+d[2],id,0)
            end
            assert(F.mask(x,y,z)==m,"connected mask "..m)
            local shape=F.layout(oak,0,x,y,z)
            verifyQuads(shape)
            local n=0
            for _,d in ipairs(dirs) do
                local ox,oz=x+.5+d[1]*.35,z+.5+d[2]*.35
                assert(Bo.overlaps(oak,0,x,y,z,ox-.02,y+1.3,oz-.02,ox+.02,y+1.4,oz+.02)==(m&d[3]~=0),"arm collision")
                if m&d[3]~=0 then n=n+1 end
            end
            assert(#shape.boxes==1+2*n and #Bo.collision(oak,0,x,y,z)==1+n,"collision decomposition")
            assert(not Bo.overlaps(oak,0,x,y,z,x+.48,y+1.5,z+.48,x+.52,y+1.6,z+.52),"height limit")
            assert(Bo.overlaps(oak,0,x,y,z,x+.48,y+1.4,z+.48,x+.52,y+1.5,z+.52),"normal jump barrier")
            assert(#require("blockoutline").edges("fence:"..m,shape.boxes)>=12)
            local t=P.raycastGrid(2,x+.5,y+1.4,z+.5,0,-1,0)
            assert(t and t.id==oak and math.abs(t.dist-.4)<1e-7,"ray uses visible height")
        end
        local cx,cz,sy=x//16,z//16,y//16
        assert(W.dirty[W.skey(cx,sy,cz)] and W.dirty[W.skey(cx+1,sy,cz)],"mesh border dirty")
        assert(W.colDirty[W.skey(cx,sy,cz)] and W.colDirty[W.skey(cx+1,sy,cz)],"collision border dirty")
        for _,d in ipairs(dirs) do put(x+d[1],y,z+d[2],0) end
        put(x+1,y,z,glass)
        assert(F.mask(x,y,z)==0,"glass no connection")
        put(x+1,y,z,gate,1)
        assert(F.mask(x,y,z)==0,"gate along wrong axis")
        put(x+1,y,z,gate,4)
        assert(F.mask(x,y,z)==2,"open gate still connects")
        put(x+1,y,z,0)
        for d=0,3 do
            for open=0,1 do
                local meta=d+open*4
                put(x,y,z,gate,meta)
                local shape=F.layout(gate,meta,x,y,z)
                verifyQuads(shape)
                assert(#shape.boxes==8 and M.single(gate,meta,A.destroyTile[0],x,y,z).n>0,"gate geometry")
                assert(#Bo.collision(gate,meta,x,y,z)==1-open,"gate collision state")
                local cb=Bo.collision(gate,meta,x,y,z)[1]
                assert(not cb or cb[5]==1.5 and (d&1==0 and cb[4]==1 and cb[3]==6/16 or d&1~=0 and cb[6]==1 and cb[1]==6/16),"collider orientation")
                local center=P.raycastGrid(1,x+.5,y+1.2,z+.5,0,-1,0)
                assert((center and center.id==gate or false)==(open==0),"open center")
                local b=shape.boxes[1]
                local t=P.raycastGrid(1,x+(b[1]+b[4])/2,y+1.2,z+(b[3]+b[6])/2,0,-1,0)
                assert(t and t.id==gate and t.meta==meta,"gate selectable when open")
            end
            put(x,y,z,gate,d)
            P.yaw=(2-(d~2))*90
            local t={x=x,y=y,z=z,id=gate,meta=d,nx=0,ny=0,nz=1}
            assert(Act.rightClick(t,nil,true,nil)=="block" and W.meta(x,y,z)==((d~2)|4),"opens away")
            assert(Act.rightClick(t,nil,true,nil)=="block" and W.meta(x,y,z)==(d~2),"gate recloses")
        end
        put(x,y,z,gate,7)
        Save.slot="qa-r19-fence"
        assert(Save.write(),"write world")
        Save.slot=oldSlot
        local data=Save.load("qa-r19-fence")
        local idx=(x&15)+(z&15)*16+y*256
        assert(data and data.edits[W.ckey(x//16,z//16)][idx]==(gate|(7<<10)),"world gate state reload")
        assert(require("inventory").checkLayout()==0,"inventory layout")
    end)
    P.yaw,Save.slot=yaw,oldSlot
    for _,v in pairs(old) do Act.setBlock(table.unpack(v)) end
    assert(ok,err)
    return "FENCECHECK: PASS 16 masks, 8 gate states, both sides, 12 recipes, shape, rays, borders, world save"
end
return Q

