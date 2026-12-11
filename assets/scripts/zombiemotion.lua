-- 20 Hz voxel locomotion. Collision and navigation consume the same block boxes.
local W,B,Box=require("world"),require("blocks"),require("bounds")
local M={R=.3,H=1.95,STEP=.6,SPEED=.23}
local min,max,abs,floor,sqrt=math.min,math.max,math.abs,math.floor,math.sqrt
local R,H,EPS=M.R,M.H,1e-7
local boxes={}
local count=0
function M.active(x,z)
    local c=W.chunk(floor(x)//16,floor(z)//16)
    return c and c.lit and require("resident").present(c)
end
function M.water(id) return B.drawKind[id]==4 end
local function push(x0,y0,z0,x1,y1,z1)
    local k=count
    boxes[k+1],boxes[k+2],boxes[k+3],boxes[k+4],boxes[k+5],boxes[k+6]=x0,y0,z0,x1,y1,z1
    count=k+6
end
local function collect(x0,y0,z0,x1,y1,z1)
    count=0
    for x=floor(x0),floor(x1-EPS) do for z=floor(z0),floor(z1-EPS) do
        if not M.active(x,z) then
            push(x,y0-1,z,x+1,y1+1,z+1)
        else
            for y=floor(y0)-1,floor(y1-EPS) do
                local id=W.get(x,y,z)
                if id~=0 then
                    if Box.isFullCollision(id) then push(x,y,z,x+1,y+1,z+1)
                    else
                        for _,q in ipairs(Box.collision(id,W.meta(x,y,z),x,y,z)) do
                            push(x+q[1],y+q[2],z+q[3],x+q[4],y+q[5],z+q[6])
                        end
                    end
                end
            end
        end
    end end
end
function M.fits(x,y,z)
    collect(x-R,y,z-R,x+R,y+H,z+R)
    for i=1,count,6 do
        if x+R>boxes[i]+EPS and x-R<boxes[i+3]-EPS and y+H>boxes[i+1]+EPS and y<boxes[i+4]-EPS
        and z+R>boxes[i+2]+EPS and z-R<boxes[i+5]-EPS then return false end
    end
    return true
end
local corners={{2,3},{1,3},{1,2}}
local function clip(a,d,k)
    if abs(d)<EPS then return 0 end
    local i,j=table.unpack(corners[k])
    for n=0,count-6,6 do
        if a[i+3]>boxes[n+i]+EPS and a[i]<boxes[n+i+3]-EPS
        and a[j+3]>boxes[n+j]+EPS and a[j]<boxes[n+j+3]-EPS then
            if d>0 and a[k+3]<=boxes[n+k]+EPS then d=min(d,max(0,boxes[n+k]-a[k+3]))
            elseif d<0 and a[k]>=boxes[n+k+3]-EPS then d=max(d,min(0,boxes[n+k+3]-a[k])) end
        end
    end
    a[k],a[k+3]=a[k]+d,a[k+3]+d
    return d
end
local function bbox(v) return {v.x-R,v.y,v.z-R,v.x+R,v.y+H,v.z+R} end
function M.support(x,y,z)
    collect(x-R,y-.07,z-R,x+R,y+H,z+R)
    return clip({x-R,y,z-R,x+R,y+H,z+R},-.065,2)>-.065
end
local function move(v,dx,dy,dz)
    if max(abs(dx),abs(dy),abs(dz))<EPS then return 0,0,0,false end
    collect(v.x-R+min(dx,0),v.y+min(dy,-.07),v.z-R+min(dz,0),
            v.x+R+max(dx,0),v.y+H+max(dy,M.STEP),v.z+R+max(dz,0))
    local a=bbox(v)
    local y=clip(a,dy,2)
    local x,z=clip(a,dx,1),clip(a,dz,3)
    local land=dy<0 and y>dy+EPS
    if (v.onGround and dy<=0 or land) and (abs(x-dx)>EPS or abs(z-dz)>EPS) then
        -- Raised alternatives on each horizontal axis order; a low ceiling
        -- clips the rise before any horizontal motion is considered.
        for order=1,2 do
            local t=bbox(v)
            local up=clip(t,M.STEP,2)
            local xx,zz
            if order==1 then xx,zz=clip(t,dx,1),clip(t,dz,3)
            else zz,xx=clip(t,dz,3),clip(t,dx,1) end
            if xx*xx+zz*zz>x*x+z*z+EPS then
                local down=clip(t,-up+min(dy,-.001),2)
                x,y,z=xx,up+down,zz
                land=down>-up+min(dy,-.001)+EPS
            end
        end
    end
    v.x,v.y,v.z=v.x+x,v.y+y,v.z+z
    return x,y,z,land
end
function M.acceleration(speed,slip)
    local friction=.91*slip
    return .98*speed*speed*(.16277136/(friction^3)),friction
end
function M.advance(v,dirX,dirZ,mult,jump)
    local id=W.get(floor(v.x),floor(v.y-.05),floor(v.z))
    local block=B.byId[id]
    local slippery=id==(B.byName.ice and B.byName.ice.id) or id==(B.byName.seasonal_ice and B.byName.seasonal_ice.id)
    local slip=block and block.slipperiness or slippery and .98 or .6
    local wet=M.water(W.get(floor(v.x),floor(v.y+.2),floor(v.z)))
    local speed=M.SPEED*mult
    local accel,drag=M.acceleration(speed,slip)
    if wet then accel,drag=.02*.98*speed,.8
    elseif not v.onGround then accel,drag=.02*.98*speed,.91 end
    local vx,vy,vz=v.vx or 0,v.vy or 0,v.vz or 0
    if jump and v.onGround and not wet then vy=.42 end
    if wet then vy=vy+.04 end
    vx,vz=vx+dirX*accel,vz+dirZ*accel
    local x,y,z,land=move(v,vx,vy,vz)
    local blocked=abs(vx-x)>EPS or abs(vz-z)>EPS
    if abs(vx-x)>EPS then vx=0 end
    if abs(vy-y)>EPS and not land then vy=0 end
    if abs(vz-z)>EPS then vz=0 end
    v.onGround=land or abs(vy)<EPS and M.support(v.x,v.y,v.z)
    if v.onGround then vy=0 end
    v.vx,v.vz=vx*drag,vz*drag
    v.vy=wet and (vy*.8-.02) or max(-3.92,(vy-.08)*.98)
    if abs(v.vx)<.003 then v.vx=0 end
    if abs(v.vz)<.003 then v.vz=0 end
    return sqrt(x*x+z*z),wet,blocked
end
return M

