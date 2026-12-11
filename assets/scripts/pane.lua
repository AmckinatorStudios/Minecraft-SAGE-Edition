-- Minecraft 1.9 multipart mesh; collision is an independent 2/16-thick union.
local B=require "blocks"
local W=require "world"
local data=require "panemodels"
local P={}
local glass=B.byName.glass.id
local bars=B.byName.iron_bars.id
local dir={{-1,0,1},{1,0,2},{0,-1,4},{0,1,8}}
function P.connects(id,meta)
    return B.opaque[id] or id==glass or B.drawKind[id]==14
        or B.doubleShape[id] and (meta or 0)&8~=0
end
function P.mask(x,y,z,get,meta)
    if not x then return 0 end
    get,meta=get or W.get,meta or W.meta
    local m=0
    for _,d in ipairs(dir) do
        local xx,zz=x+d[1],z+d[2]
        local id=get(xx,y,zz)
        if P.connects(id,B.doubleShape[id] and meta(xx,y,zz) or 0) then m=m|d[3] end
    end
    return m
end
local a,b=7/16,9/16
local shapes={}
for mask=0,15 do
    local boxes={}
    -- Merge straight pieces; cross/tee arms do not overlap the collider spine.
    local ew,ns=mask&3,mask&12
    if ew~=0 then
        boxes[1]={ew&1~=0 and 0 or a,0,a,ew&2~=0 and 1 or b,1,b}
        if ns&4~=0 then boxes[#boxes+1]={a,0,0,b,1,a} end
        if ns&8~=0 then boxes[#boxes+1]={a,0,b,b,1,1} end
    else
        boxes[1]={a,0,ns&4~=0 and 0 or a,b,1,ns&8~=0 and 1 or b}
    end
    shapes[mask]={boxes=boxes}
end
function P.shape(mask) return shapes[mask] end

-- Faces are authored in a texture-top origin. Parameterize the face by
-- unrotated corners before turning positions and normal; reversed UV ranges
-- are intentional and neither sorted nor snapped by the baking step.
local norms={{0,1,0},{0,-1,0},{1,0,0},{-1,0,0},{0,0,1},{0,0,-1}}
local corners={
    {{0,1,0},{0,1,1},{1,1,1},{1,1,0}},{{0,0,0},{1,0,0},{1,0,1},{0,0,1}},
    {{1,0,0},{1,1,0},{1,1,1},{1,0,1}},{{0,0,0},{0,0,1},{0,1,1},{0,1,0}},
    {{0,0,1},{1,0,1},{1,1,1},{0,1,1}},{{0,0,0},{0,1,0},{1,1,0},{1,0,0}}
}
local function turn(x,z,k,c)
    if k==1 then return c-z,x elseif k==2 then return c-x,c-z
    elseif k==3 then return z,c-x end
    return x,z
end
local function faceTurn(f,k)
    if f<=2 then return f end
    local n=norms[f]
    local x,z=turn(n[1],n[3],k,0)
    return x==1 and 3 or x==-1 and 4 or z==1 and 5 or 6
end
local function uvOf(f,p)
    if f==1 then return p[1],p[3] elseif f==2 then return p[1],1-p[3]
    elseif f==3 then return 1-p[3],1-p[2] elseif f==4 then return p[3],1-p[2]
    elseif f==5 then return p[1],1-p[2] end
    return 1-p[1],1-p[2]
end
local function emit(out,list,k,dropOuterCaps)
    for part,element in ipairs(list) do
        local b=element[1]
        for _,face in ipairs(element[2]) do
            local f=face[1]
            -- side_alt carries outer and inset copies of the same cap.
            -- Keep the 0.001/15.999 faces and drop only the redundant pair.
            if not (dropOuterCaps and part==2 and f<=2) then
                local q={face=faceTurn(f,k),pts={},uv={},edge=face[7]==1,
                    cull=face[6]~=0 and faceTurn(face[6],k) or nil}
                for i,p in ipairs(corners[f]) do
                    local x,z=turn(b[1]+p[1]*(b[4]-b[1]),b[3]+p[3]*(b[6]-b[3]),k,16)
                    q.pts[i]={x/16,(b[2]+p[2]*(b[5]-b[2]))/16,z/16}
                    local u,v=uvOf(f,p)
                    q.uv[i]={(face[2]+u*(face[4]-face[2]))/16,1-(face[3]+v*(face[5]-face[3]))/16}
                end
                out[#out+1]=q
            end
        end
    end
end
local barsGeo,glassGeo={},{}
for m=0,15 do
    local q={}
    local b=data.bars
    emit(q,b.post_ends,0)
    if m==0 then emit(q,b.post,0)
    elseif m==4 then emit(q,b.cap,0)
    elseif m==2 then emit(q,b.cap,1)
    elseif m==8 then emit(q,b.cap_alt,0)
    elseif m==1 then emit(q,b.cap_alt,1) end
    if m&4~=0 then emit(q,b.side,0) end
    if m&2~=0 then emit(q,b.side,1) end
    if m&8~=0 then emit(q,b.side_alt,0,true) end
    if m&1~=0 then emit(q,b.side_alt,1,true) end
    barsGeo[m]=q
    q={}
    local g=data.glass
    emit(q,g.post,0)
    if m&4~=0 then emit(q,g.side,0) else emit(q,g.noside,0) end
    if m&2~=0 then emit(q,g.side,1) else emit(q,g.noside_alt,0) end
    if m&8~=0 then emit(q,g.side_alt,0) else emit(q,g.noside_alt,1) end
    if m&1~=0 then emit(q,g.side_alt,1) else emit(q,g.noside,3) end
    glassGeo[m]=q
end
function P.geometry(id,mask) return (id==bars and barsGeo or glassGeo)[mask] end
return P

