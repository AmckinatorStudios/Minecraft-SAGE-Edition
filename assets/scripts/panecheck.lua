local B=require "blocks"
local W=require "world"
local Pane=require "pane"
local Q={}
local dirs={{-1,0,1},{1,0,2},{0,-1,4},{0,1,8}}
local ir=B.byName.iron_bars.id
local norms={{0,1,0},{0,-1,0},{1,0,0},{-1,0,0},{0,0,1},{0,0,-1}}
local function verifyShape(m)
    local s=Pane.shape(m)
    local points={.125,.5,.875}
    local bits={{0,4,0},{1,16,2},{0,8,0}}
    for zi,z in ipairs(points) do for xi,x in ipairs(points) do
        local n=0
        for _,b in ipairs(s.boxes) do
            assert(b[2]==0 and b[5]==1,"physical height")
            if x>b[1] and x<b[4] and z>b[3] and z<b[6] then n=n+1 end
        end
        local bit=bits[zi][xi]
        assert(n==((bit==16 or bit&m~=0) and 1 or 0),"collision coverage")
    end end
end
local function verifyMesh(id,m,M)
    local quads=Pane.geometry(id,m)
    local light={12,7,12,7,12,7,12,7}
    local baked=M.paneMesh(id,m,light)
    local off=id==ir and 16 or 0
    assert(baked.n==4*#quads and #baked.index==6*#quads)
    local insetLow,insetHigh,cull=0,0,0
    for k,q in ipairs(quads) do
        local a,b,c=q.pts[1],q.pts[2],q.pts[3]
        local ux,uy,uz=b[1]-a[1],b[2]-a[2],b[3]-a[3]
        local vx,vy,vz=c[1]-a[1],c[2]-a[2],c[3]-a[3]
        local n=norms[q.face]
        assert(n[1]*(uy*vz-uz*vy)+n[2]*(uz*vx-ux*vz)+n[3]*(ux*vy-uy*vx)>0,"face winding")
        for i=1,4 do
            local j=(k-1)*4+i
            assert(q.uv[i][1]>=0 and q.uv[i][1]<=1 and q.uv[i][2]>=0 and q.uv[i][2]<=1,"UV bounds")
            assert(baked.uv2[j*2-1]==12+off and baked.uv2[j*2]==7,"sky/block lights")
            for a=1,3 do assert(baked.normal[(j-1)*3+a]==n[a],"no AO on panes") end
        end
        if a[2]==.001/16 and q.face<=2 then insetLow=insetLow+1 end
        if a[2]==15.999/16 and q.face<=2 then insetHigh=insetHigh+1 end
        if q.cull then cull=cull+1 end
    end
    if id==ir then
        assert(insetLow>=2 and insetHigh>=2,"inset caps")
        if m==0 then assert(#quads==8,"isolated crossed post") end
        if m==12 then
            local vertical=0
            for _,q in ipairs(quads) do
                if q.face==3 or q.face==4 then
                    assert(q.pts[1][1]==.5,"no doubled slab sides")
                    vertical=vertical+1
                end
            end
            assert(vertical==4,"continuous zero-thickness pair")
        end
    end
    local stone=B.byName.stone.id
    assert(M.paneMesh(id,m,light,{stone,stone,stone,stone,stone,stone}).n==baked.n-cull*4,"face-specific culling")
end
function Q.check(player)
    local C=require "crafting"
    local M=require "mesher"
    local Bo=require "bounds"
    local A=require "interact"
    local Atlas=require "atlas"
    local Hand=require "hand"
    local x,z=(math.floor(player.pos.x)//16)*16+15,math.floor(player.pos.z)
    local y=math.min(W.HEIGHT-4,math.max(98,math.floor(player.pos.y)+12))
    local old={{x,y,z,W.get(x,y,z),W.meta(x,y,z)}}
    for _,d in ipairs(dirs) do old[#old+1]={x+d[1],y,z+d[2],W.get(x+d[1],y,z+d[2]),W.meta(x+d[1],y,z+d[2])} end
    local count=0
    local ok,err=pcall(function()
        local pane,stone,glass=B.byName.glass_pane.id,B.byName.stone.id,B.byName.glass.id
        for j,id in ipairs({pane,ir}) do
            local g={}
            for k=1,6 do g[k]={id=j==1 and glass or B.byName.iron_ingot.id} end
            local r=C.match(g,{size=3})
            assert(r and r.out==id and r.n==16,"pane recipe")
            assert(not Hand.isCube(id) and require("avatarheld").profile(id,"main")[7]==.55,"sprite display")
            assert(A.setBlock(x,y,z,id),"pane fixture")
            for m=0,15 do
                verifyShape(m)
                verifyMesh(id,m,M)
                for i,d in ipairs(dirs) do
                    local nx,nz=x+d[1],z+d[2]
                    local nd=m&d[3]~=0 and ({ir,stone,glass,pane})[i] or 0
                    if W.get(nx,y,nz)~=nd then assert(A.setBlock(nx,y,nz,nd),"fixture neighbor") end
                end
                assert(Pane.mask(x,y,z)==m,"neighbor mask")
                assert(#require("blockoutline").edges("pane:"..m,Bo.pickBoxes(id,0,x,y,z))>=12,"outline")
                local t=player.raycastGrid(2,x+.5,y+1.5,z+.5,0,-1,0)
                local miss=player.raycastGrid(.9,x+.15,y+1.2,z+.15,0,-1,0)
                assert(t and t.id==id and t.dist==.5 and not miss,"raycast")
                local mesh=M.single(id,0,Atlas.destroyTile[0],x,y,z)
                assert(mesh.n>0 and #mesh.uv2==mesh.n*2 and mesh.uv2[1]>=16,"crack cutout coordinates")
                count=count+1
            end
        end
        local north=Pane.geometry(ir,4)
        local foundWest=false
        for _,q in ipairs(north) do
            if q.face==4 and q.pts[1][3]==0 and q.pts[2][3]==.5 then
                assert(q.uv[1][1]==1 and q.uv[2][1]==.5,"reversed north span UV")
                foundWest=true
            end
        end
        assert(foundWest,"north side detected")
        local cx,cz,sy=x//16,z//16,y//16
        assert(W.dirty[W.skey(cx,sy,cz)] and W.dirty[W.skey(cx+1,sy,cz)]
            and W.colDirty[W.skey(cx+1,sy,cz)],"chunk edge invalidation")
    end)
    for _,v in ipairs(old) do if W.get(v[1],v[2],v[3])~=v[4] then A.setBlock(table.unpack(v)) end end
    assert(ok,err)
    return "PANECHECK: PASS "..count.."/32 masks, model/UV, cutout, lights, caps, collision, world boundaries"
end
return Q

