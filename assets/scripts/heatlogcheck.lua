local B,W=require "blocks",require "world"
local Q={}
function Q.logs()
    local Shape,A,M=require "blockshape",require "atlas",require "mesher"
    local n=0
    for _,name in ipairs(B.logMaterials) do
        local vertical=B.byName[name.."_vertical_slab"].id
        local flat=B.byName[name.."_slab"].id
        for _,d in ipairs({{flat,0,2},{flat,1,2},{vertical,0,1},{vertical,1,1},{vertical,2,3},{vertical,3,3}}) do
            local id,meta,axis=table.unpack(d)
            local mesh=M.shapeItem(id,meta)
            local cross=0
            for i=1,mesh.n do
                local cap=mesh.normal[(i-1)*3+axis]~=0
                if cap then cross=cross+1 end
                local tile=A.blockTiles[id][cap and "top" or "side"]
                local u,v,w=A.tileOrigin(tile)
                local x,y=mesh.uv[i*2-1],mesh.uv[i*2]
                assert(x>=u-1e-8 and x<=u+w+1e-8 and y>=v-1e-8 and y<=v+w+1e-8,"wrong grain face")
            end
            assert(cross>0 and cross<mesh.n,"missing end caps")
            if id==vertical then
                local b=Shape.boxes(Shape.mask(id,meta))[1]
                assert(b[axis+3]-b[axis]==.5 and b[5]-b[2]==1,"not the rotated dimensions")
                local merged,m=Shape.combine(id,meta,id)
                assert(merged==id and B.logSlabAxis(id,m)==axis and Shape.mask(id,m)==255,"merge grain axis")
            end
            n=n+1
        end
    end
    return "LOGROTATECHECK: PASS "..n.."/36 grain sides and cut faces, saved slab axis"
end
function Q.ice(p)
    local A,F,T,L=require "interact",require "furnace",require "winterground",require "light"
    local ice,water,torch=B.byName.ice.id,B.byName.water.id,B.byName.torch.id
    local furnace,lit=B.byName.furnace.id,B.byName.lit_furnace.id
    local x,z=math.floor(p.pos.x),math.floor(p.pos.z)
    local y=math.min(W.HEIGHT-4,math.max(102,math.ceil(p.pos.y)+14))
    local old={}
    local function set(dx,dz,id,meta,dy)
        local xx,zz,yy=x+dx,z+dz,y+(dy or 0)
        local k=L.pack(xx,yy,zz)
        old[k]=old[k] or {xx,yy,zz,W.get(xx,yy,zz),W.meta(xx,yy,zz)}
        if W.get(xx,yy,zz)~=id or W.meta(xx,yy,zz)~=(meta or 0) then assert(A.setBlock(xx,yy,zz,id,meta),"heat fixture") end
    end
    local function tickHeat()
        T.processHeat(A.setBlock,T.MELT_DELAY)
        for _=1,10 do if not T.processHeat(A.setBlock) then break end end
    end
    local ok,err=pcall(function()
        local stone=B.byName.stone.id
        set(1,0,stone,0,1) -- ice under a roof, not a surface weather column
        set(1,0,ice)
        set(-2,0,ice,8)
        set(0,3,ice)
        set(0,0,torch,5)
        assert(not T.processHeat(A.setBlock,2.9) and W.get(x+1,y,z)==ice,"melted before delay")
        tickHeat()
        assert(W.get(x+1,y,z)==water and W.get(x-2,y,z)==water,"torch threshold")
        assert(W.get(x,y,z+3)==ice and not T.warm(x,y,z+3),"distant ice melted")
        set(0,0,0)
        set(6,0,furnace)
        set(7,0,ice)
        tickHeat()
        assert(W.get(x+7,y,z)==ice,"cold furnace melted ice")
        local f=F.at(x+6,y,z)
        f.slots[1]={id=B.byName.iron_ore.id,n=1}
        f.slots[2]={id=B.byName.coal.id,n=1}
        F.update(0.05)
        assert(W.get(x+6,y,z)==lit and T.warm(x+7,y,z),"furnace ignition")
        tickHeat()
        assert(W.get(x+7,y,z)==water,"lit furnace did not melt ice")
        set(7,0,ice) -- ice replaces water, which has equal opacity.
        assert(T.warm(x+7,y,z),"retained heat")
        tickHeat()
        assert(W.get(x+7,y,z)==water,"placing ice into existing heat")
        set(7,0,ice)
        set(6,0,0)
        tickHeat()
        assert(W.get(x+7,y,z)==ice,"stale heat after furnace removed")
    end)
    for _,v in pairs(old) do if W.get(v[1],v[2],v[3])~=v[4] then A.setBlock(table.unpack(v)) end end
    F.update(0)
    assert(ok,err)
    return "ICEHEATCHECK: PASS torch near/far, roof, inactive/active furnace, warm placement, cancellation"
end
return Q
