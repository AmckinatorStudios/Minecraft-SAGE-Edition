-- Bottom HUD layout in Minecraft GUI units. x is relative to floor(W/2);
-- inset is the distance from H to the top of a rectangle (not to its centre).
local U=require "ui"
local L={BAR_X=-91,BAR_TOP=22,BAR_W=182,BAR_H=22,XP_TOP=29,XP_H=5,
    LEVEL_TOP=35,STATUS_TOP=39,AIR_TOP=49,TITLE_TOP=59,ICON=9,STEP=8}
local HALF,HEIGHT=128,64
local roots={}
local lastWidth
local function centerOffset(w)
    if w<=0 then return 0 end
    local logical=w/U.HUD
    return (math.floor(math.ceil(logical-1e-5)/2)-logical/2)*U.HUD
end
function L.update()
    if #roots==0 then return end
    local w=ui.size().x
    if w==lastWidth then return end
    lastWidth=w
    local dx=centerOffset(w)
    for _,root in ipairs(roots) do root.place(dx,0) end
end
function L.group(screen,name)
    local S=U.HUD
    local root=U.base(screen,name,"bottom",centerOffset(ui.size().x),0,HALF*2*S,HEIGHT*S)
    roots[#roots+1]=root
    return root
end
function L.rect(x,inset,w,h)
    local S=U.HUD -- the shared authoring factor; the engine applies the user's GUI Scale.
    return (HALF+x)*S,(HEIGHT-inset)*S,w*S,h*S
end
function L.sprite(parent,name,x,top,w,h,path,sprite)
    local ax,ay,aw,ah=L.rect(x,top,w,h)
    return ui.image{parent=parent,name=name,anchor="top_left",x=ax,y=ay,w=aw,h=ah,
        image=path,sprite=sprite,sharp=true}
end
function L.slot(parent,name,x,top)
    local ax,ay,aw=L.rect(x,top,16,16)
    return U.slot(parent,name,"top_left",ax,ay,aw)
end
function L.text(parent,name,x,top,w,h,color,order,shadow,font)
    local ax,ay,aw,ah=L.rect(x,top,w,h)
    return ui.text{parent=parent,name=name,anchor="top_left",x=ax,y=ay,w=aw,h=ah,pad=0,
        text="",font=font or U.FONT,size=8*U.HUD,align="center",valign="top",
        text_color=color,shadow_offset=shadow and U.HUD or 0,order=order}
end
function L.heartX(i) return L.BAR_X + (i-1)*L.STEP end
function L.foodX(i) return -L.BAR_X-L.ICON - (i-1)*L.STEP end
function L.slotX(i) return L.BAR_X+3 + (i-1)*20 end
function L.selectX(i) return L.BAR_X-1 + (i-1)*20 end
return L

