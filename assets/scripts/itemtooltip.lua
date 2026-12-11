-- Pixel geometry of the classic item tooltip, in GUI pixels.
local U = require "ui"
local B = require "blocks"
local metrics = require "tooltip_metrics"
local T = {}
local root, panel, edges, labels
local lastLines, lastX, lastY, lastW, lastH
local white, gray = 0xFFFFFF, 0xAAAAAA

local function rgba(rgb, a)
    return Vec4((rgb >> 16 & 255)/255, (rgb >> 8 & 255)/255, (rgb & 255)/255, a/255)
end

function T.layout(w, h, cx, cy, sw, sh)
    local x,y = cx+12,cy-12
    if x+w+4>sw then x=cx-16-w end
    return math.max(4,math.min(x,sw-w-4)),math.max(4,math.min(y,sh-h-6))
end

local function advance(cp) return metrics[cp] or metrics[63] or 6 end
local function wrap(out,s,color,maxW,maxRows)
    s=tostring(s)
    if not utf8.len(s) then return end
    for paragraph in (s..'\n'):gmatch('(.-)\n') do
        local start,width,space,spaceW=1,0
        local function line(stop,n)
            out[#out+1]={text=paragraph:sub(start,stop),color=color,width=n}
        end
        while #out<maxRows do
            local split=false
            for pos,cp in utf8.codes(paragraph:sub(start)) do
                local i=start+pos-1
                local a=advance(cp)
                if width+a>maxW and i>start then
                    if space and space>start then
                        line(space-1,spaceW); start=space+1
                    else
                        line(i-1,width); start=i
                    end
                    width,space,split=0,nil,true
                    break
                end
                if cp==32 then space,spaceW=i,width end
                width=width+a
            end
            if not split then line(#paragraph,width); break end
        end
    end
end

function T.lines(stack, maxW, maxRows)
    local def=stack and B.byId[stack.id]
    if not def then return {} end
    local out={}
    wrap(out,stack.title or B.title(stack.id),stack.titleColor or def.titleColor or white,maxW,maxRows)
    local extra=stack.tooltip or def.tooltip
    if type(extra)=="string" then extra={extra} end
    for _,l in ipairs(extra or {}) do
        if #out>=maxRows then break end
        if type(l)=="table" then
            wrap(out,l.text or "",l.color or gray,maxW,maxRows)
        else
            wrap(out,l,gray,maxW,maxRows)
        end
    end
    return out
end

function T.build()
    if root then root.remove() end
    root=ui.screen{name="Item Tooltip",order=500,input=false}
    panel=U.base(root,"Classic tooltip","top_left",0,0,8,8)
    local back=rgba(0x100010,240)
    local b1,b2=rgba(0x5000FF,80),rgba(0x28007F,80)
    edges,labels={},{}
    for i=1,9 do
        local c=i<=5 and back or i==9 and b2 or b1
        edges[i]=ui.panel{parent=panel,name="Tooltip strip "..i,anchor="top_left",
            x=0,y=0,w=1,h=1,color=c,gradient=(i==6 or i==7) and b2 or nil}
    end
    panel.visible=false
    lastLines,lastX,lastY,lastW,lastH=nil,nil,nil,nil,nil
end

function T.hide()
    if panel and lastLines then panel.visible=false end
    lastLines=nil
end

function T.update(stack,cursor,view)
    if not stack or not panel or cursor.x<0 or cursor.y<0 or cursor.x>=view.x or cursor.y>=view.y then
        T.hide(); return
    end
    local s=U.WIN
    local sw,sh=math.floor(view.x/s),math.floor(view.y/s)
    if sw<24 or sh<24 then T.hide(); return end
    local lines
    -- Cache the expensive UTF-8 width and wrapping for the hovered stack only.
    if lastLines and lastLines.stack==stack and lastLines.sw==sw and lastLines.sh==sh then
        lines=lastLines
    else
        lines=T.lines(stack,sw-10,math.max(1,(sh-18)//10+1))
        if #lines==0 then T.hide(); return end
        lines.stack,lines.sw,lines.sh=stack,sw,sh
    end
    local w,h=lines.width,lines.height
    if not w then
        w,h=1,#lines==1 and 8 or #lines*10
        for _,line in ipairs(lines) do w=math.max(w,math.ceil(line.width)) end
        lines.width,lines.height=w,h
    end
    local x,y=T.layout(w,h,math.floor(cursor.x/s),math.floor(cursor.y/s),sw,sh)
    if x~=lastX or y~=lastY or w~=lastW or h~=lastH then
        panel.place((x-4)*s,(y-4)*s,(w+8)*s,(h+8)*s)
        lastX,lastY,lastW,lastH=x,y,w,h
    end
    if lines~=lastLines then
        local function rect(i,x,y,w,h) edges[i].place(x*s,y*s,w*s,h*s) end
        rect(1,1,0,w+6,1); rect(2,1,h+7,w+6,1)
        rect(3,1,1,w+6,h+6); rect(4,0,1,1,h+6); rect(5,w+7,1,1,h+6)
        rect(6,1,2,1,h+4); rect(7,w+6,2,1,h+4)
        rect(8,1,1,w+6,1); rect(9,1,h+6,w+6,1)
        for i,line in ipairs(lines) do
            local color=rgba(line.color,255)
            local label=labels[i]
            if not label then
                label=ui.text{parent=panel,name="Tooltip text "..i,anchor="top_left",
                    x=0,y=0,w=1,h=1,font="assets/fonts/tooltip-classic.png",size=9*s,align="left",valign="top",pad=0,shadow_offset=s}
                labels[i]=label
            end
            label.place(4*s,(i==1 and 4 or 6+(i-1)*10)*s,(w+2)*s,9*s)
            label.text,label.text_color,label.visible=line.text,color,true
        end
        for i=#lines+1,#labels do labels[i].visible=false end
        panel.visible=true
        lastLines=lines
    end
end

function T.selfCheck()
    local stack={id=B.byName.stick.id,titleColor=0xFF55FF,tooltip={"First", {text="Second",color=0x55FF55}}}
    local l=T.lines(stack,200,12)
    assert(#l==3 and l[1].text=="Stick" and l[1].color==0xFF55FF and l[2].color==gray and l[3].color==0x55FF55)
    assert(#T.lines({id=stack.id,title=string.rep("W",60)},advance(87)*5,40)==12)
    assert(#T.lines(nil,64,12)==0)
    local x,y=T.layout(48,8,20,20,320,240)
    assert(x==32 and y==8)
    x,y=T.layout(48,20,319,239,320,240)
    assert(x==255 and y==214)
    x,y=T.layout(310,20,0,0,320,240)
    assert(x==4 and y==4)
    return "TOOLTIPCHECK: PASS color, wrapping, screen edges"
end
return T
