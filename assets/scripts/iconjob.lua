-- ---------------------------------------------------------------------------
-- iconjob.lua — иконка предмета 128×128 из пикселей картинок: чистая функция
-- для фонового потока движка (tasks.run) и для главного потока, если задач
-- нет. Пиксели — массивы 0xRRGGBBAA (texture.read) по строкам снизу вверх;
-- результат — такой же массив S×S для texture.write.
--
-- Прежде иконка считалась попиксельно на главном потоке через get/set
-- холста — 16 тысяч вызовов и цветов-объектов на иконку, сотни миллисекунд:
-- меню и первые секунды в мире дёргались, пока шёл лист иконок.
-- ---------------------------------------------------------------------------
local J = {}

local floor, min, max = math.floor, math.min, math.max

local function byte(v)
    v = floor(v + 0.5)
    if v < 0 then return 0 elseif v > 255 then return 255 end
    return v
end

local function pack(r, g, b, a) return (r << 24) | (g << 16) | (b << 8) | a end

-- Пиксель (x, y) картинки src = {px, w, h}; за краем — прозрачный.
local function at(src, x, y)
    if x < 0 or y < 0 or x >= src.w or y >= src.h then return 0 end
    return src.px[y * src.w + x + 1] or 0
end

-- Плоская иконка: картинка во всю клетку, кадр frame полосы (0 — верхний),
-- tint — множители цвета, почти прозрачное (< 0.1) — пусто.
function J.flat(S, src, tint, frame)
    local out = {}
    local w = src.w
    local sy0 = src.h - w * ((frame or 0) + 1)
    local i = 1
    for py = 0, S - 1 do
        for px = 0, S - 1 do
            local c = at(src, px * w // S, sy0 + py * w // S)
            local r, g, b, a = (c >> 24) & 255, (c >> 16) & 255, (c >> 8) & 255, c & 255
            if a < 25.5 then
                out[i] = 0
            else
                if tint then r, g, b = byte(r * tint[1]), byte(g * tint[2]), byte(b * tint[3]) end
                out[i] = pack(r, g, b, a)
            end
            i = i + 1
        end
    end
    return out
end

-- Выборка грани: u, v — доли 0..1 (v снизу вверх), кадр — верхний квадрат.
local function sample(src, tint, u, v)
    local w = src.w
    local x = min(w - 1, floor(u * w))
    local y = min(w - 1, floor(v * w))
    local c = at(src, x, src.h - w + y)
    local r, g, b, a = ((c >> 24) & 255) / 255, ((c >> 16) & 255) / 255, ((c >> 8) & 255) / 255, (c & 255) / 255
    if tint then return r * tint[1], g * tint[2], b * tint[3], a end
    return r, g, b, a
end

-- Изометрическая иконка куба: верх, правый бок (+X, тень 0.6) и левый (+Z,
-- 0.8), как в мире. faces = {top = {src, tint}, right = …, left = …};
-- box — коробка предмета {x0, y0, z0, x1, y1, z1} (люк — плита).
function J.cube(S, faces, box)
    local out = {}
    local by0, by1 = box and box[2] or 0, box and box[5] or 1
    local s = S * 0.47
    local k = 0.866 * s
    local cxp, base = S / 2, S * 0.04
    local i = 1
    for py = 0, S - 1 do
        for px = 0, S - 1 do
            local fx, fy = px + 0.5, py + 0.5
            local a = (fx - cxp) / k
            local r, g, b, al, shade = 0, 0, 0, 0, 1
            local bsum = 2 - (fy + (1 - by1) * s - base - s) / (0.5 * s)
            local X, Z = (a + bsum) / 2, (bsum - a) / 2
            if X >= 0 and X <= 1 and Z >= 0 and Z <= 1 then
                r, g, b, al = sample(faces.top[1], faces.top[2], X, 1 - Z)
            else
                local Y, u, face
                if a >= 0 then
                    local z = 1 - a
                    Y = (fy - base - (1 - z) * 0.5 * s) / s
                    u, face, shade = 1 - z, faces.right, 0.6
                else
                    local x = a + 1
                    Y = (fy - base - (1 - x) * 0.5 * s) / s
                    u, face, shade = x, faces.left, 0.8
                end
                if Y >= by0 and Y <= by1 and u >= 0 and u <= 1 then
                    r, g, b, al = sample(face[1], face[2], u, Y)
                end
            end
            if al > 0.5 then
                out[i] = pack(byte(r * shade * 255), byte(g * shade * 255), byte(b * shade * 255), 255)
            else
                out[i] = 0
            end
            i = i + 1
        end
    end
    return out
end

-- Orthographic depth test of the actual AABB union; UVs remain cell-scaled.
function J.shape(S, faces, boxes, centered, rotatedLog)
    local out={}
    local s,k=S*.47,S*.47*.866
    local cx,cy=S/2,S*.04+s
    if centered then
        local minX,maxX,minY,maxY=math.huge,-math.huge,math.huge,-math.huge
        for _,b in ipairs(boxes) do
            minX,maxX=min(minX,b[1]-b[6]),max(maxX,b[4]-b[3])
            minY,maxY=min(minY,(b[1]+b[3])/2-b[5]),max(maxY,(b[4]+b[6])/2-b[2])
        end
        cx,cy=cx-(minX+maxX)*k/2,S/2-(minY+maxY)*s/2
    end
    local i=0
    for py=0,S-1 do for px=0,S-1 do
        i=i+1
        local a=(px+.5-cx)/k
        local h=(py+.5-cy)/s
        local best,face,u,v,shade=-math.huge
        for _,b in ipairs(boxes) do
            local x,z=b[5]-h+a/2,b[5]-h-a/2
            local t=b[5]
            if x>=b[1] and x<=b[4] and z>=b[3] and z<=b[6] and t>best then
                best,face,u,v,shade=t,faces.top,x,1-z,1
                if rotatedLog then u,v=z,1-x end
            end
            local yy,zz=h+b[4]-a/2,b[4]-a
            t=yy
            if yy>=b[2] and yy<=b[5] and zz>=b[3] and zz<=b[6] and t>best then
                best,face,u,v,shade=t,faces.right,1-zz,yy,.6
            end
            local xx=b[6]+a;yy=h+b[6]+a/2;t=yy
            if yy>=b[2] and yy<=b[5] and xx>=b[1] and xx<=b[4] and t>best then
                best,face,u,v,shade=t,faces.left,xx,yy,.8
                if rotatedLog then u,v=1-yy,1-xx end
            end
        end
        if best>-math.huge then
            local r,g,b,a=sample(face[1],face[2],u,v)
            out[i]=a>.5 and pack(byte(r*shade*255),byte(g*shade*255),byte(b*shade*255),255) or 0
        else out[i]=0 end
    end end
    return out
end

-- Задача целиком: job = {kind = "flat"|"cube", ...} (см. atlas.lua).
local function fenceIcon(S,job)
    local faces,out,depth={},{},{}
    -- Minecraft 1.9 display.gui profiles for fence_inventory and
    -- fence_gate_closed. Project the geometry, not a flipped bitmap.
    local yaw=math.rad(job.gate and 45 or 135)
    local cy,sy=math.cos(yaw),math.sin(yaw)
    local cp,sp=math.sqrt(3)/2,.5
    local scale=S*(job.gate and .8 or .625)
    local shift=job.gate and -S/16 or 0
    local normals={{0,1,0},{0,-1,0},{1,0,0},{-1,0,0},{0,0,1},{0,0,-1}}
    for _,q in ipairs(job.quads) do
        local n=normals[q.face]
        if (n[3]*cy-n[1]*sy)*cp+n[2]*sp>1e-8 then
            local pts={}
            for i,p in ipairs(q.pts) do
                local px,py,pz=p[1]-.5,p[2]-.5,p[3]-.5
                local x,z=px*cy+pz*sy,pz*cy-px*sy
                pts[i]={S/2+x*scale,S/2+(py*cp-z*sp)*scale+shift,py*sp+z*cp}
            end
            faces[#faces+1]={pts,q.uv,q.face<=2 and 1 or q.face<=4 and .6 or .8}
        end
    end
    for i=1,S*S do out[i]=0 end
    for _,data in ipairs(faces) do
        local pts,uv,shade=data[1],data[2],data[3]
        local a,c,d=pts[1],pts[2],pts[4]
        local ux,uy=c[1]-a[1],c[2]-a[2]
        local vx,vy=d[1]-a[1],d[2]-a[2]
        local inv=1/(ux*vy-uy*vx)
        for y=max(0,floor(min(a[2],c[2],d[2],pts[3][2]))),min(S-1,floor(max(a[2],c[2],d[2],pts[3][2]))) do
            for x=max(0,floor(min(a[1],c[1],d[1],pts[3][1]))),min(S-1,floor(max(a[1],c[1],d[1],pts[3][1]))) do
                local dx,dy=x+.5-a[1],y+.5-a[2]
                local u,v=(dx*vy-dy*vx)*inv,(dy*ux-dx*uy)*inv
                local z=a[3]+(c[3]-a[3])*u+(d[3]-a[3])*v
                local k=x+y*S+1
                if u>=0 and u<=1 and v>=0 and v<=1 and z>(depth[k] or -math.huge) then
                    local U=uv[1][1]+(uv[2][1]-uv[1][1])*u+(uv[4][1]-uv[1][1])*v
                    local V=uv[1][2]+(uv[2][2]-uv[1][2])*u+(uv[4][2]-uv[1][2])*v
                    local rr,gg,bb,aa=sample(job.src,job.tint,U,V)
                    if aa>.5 then
                        out[k]=pack(byte(rr*shade*255),byte(gg*shade*255),byte(bb*shade*255),255)
                        depth[k]=z
                    end
                end
            end
        end
    end
    return out
end
function J.build(S, job)
    if job.kind=="fence" then return fenceIcon(S,job) end
    if job.kind == "flat" then return J.flat(S, job.src, job.tint, job.frame) end
    if job.boxes then return J.shape(S,job.faces,job.boxes,job.centered,job.rotatedLog) end
    -- The fast cube icon only supports vertical bounds. Inset sides need the
    -- same cell-sized UVs as the held/world mesh, not transparent border pixels.
    local box = job.box
    if box and (box[1] ~= 0 or box[3] ~= 0 or box[4] ~= 1 or box[6] ~= 1) then
        return J.shape(S, job.faces, {box})
    end
    return J.cube(S, job.faces, job.box)
end

return J
