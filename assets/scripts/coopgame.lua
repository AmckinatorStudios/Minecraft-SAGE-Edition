-- Game adapter. Host owns simulation, inventories, containers and saves.
local N=require "coop"
local P,W,C,Inv=require("player"),require("world"),require("chunks"),require("inventory")
local B,Act,Sky=require("blocks"),require("interact"),require("sky")
local Anim,Hud,Hurt,XP=require("anim"),require("hud"),require("hurt"),require("experience")
local M={actors={},saved={},remote={},input={forward=0,strafe=0}}
local lastInventorySeq=-1
local function finite(n,limit) return type(n)=="number" and n==n and math.abs(n)<(limit or 1e8) end
local function copy(t) if t==nil then return nil end;local o={};for k,v in pairs(t) do o[k]=type(v)=="table" and copy(v) or v end;return o end
local invKeys={"slots","selected","held","grid","gridSize","chest","furnace","window"}
local activeActor
local function proxy(module,target)
    local saved,meta={},getmetatable(module)
    for k,v in pairs(module) do saved[k]=v;rawset(module,k,nil) end
    setmetatable(module,{__index=target,__newindex=target})
    return function()
        for k in pairs(module) do rawset(module,k,nil) end
        setmetatable(module,meta)
        for k,v in pairs(saved) do rawset(module,k,v) end
    end
end
local function context(actor,fn)
    if activeActor==actor then return fn() end
    local before=activeActor;activeActor=actor
    local oldInv,oldXP={},{}
    for _,k in ipairs(invKeys) do oldInv[k]=Inv[k];Inv[k]=actor[k] end
    for _,k in ipairs({"level","total","progress"}) do oldXP[k]=XP[k];XP[k]=actor.experience[k] end
    local restore={proxy(P,actor.player),proxy(Anim,actor.anim),proxy(Hud,actor.hud),proxy(Hurt,actor.hurt)}
    local result={pcall(fn)}
    for i=#restore,1,-1 do restore[i]() end
    for _,k in ipairs({"level","total","progress"}) do actor.experience[k]=XP[k];XP[k]=oldXP[k] end
    for _,k in ipairs(invKeys) do actor[k]=Inv[k];Inv[k]=oldInv[k] end
    activeActor=before
    if not result[1] then logError("LAN command: "..tostring(result[2]));return false,"Host rejected the action." end
    return table.unpack(result,2)
end
local function inventory(a)
    local function use(u) return u and {id=u.id,action=u.action,count=u.count,max=u.max} end
    return {slots=copy(a.slots),held=copy(a.held),grid=copy(a.grid),seq=a.commandSeq or 0,
        food=a.hud.saveFood(),experience=copy(a.experience),
        use=use(a.anim.use),offUse=use(a.anim.offUse),hurt={time=a.hurt.hurtTime,resist=a.hurt.resist}}
end
local function pose(p)
    return {x=p.pos.x,y=p.pos.y,z=p.pos.z,yaw=p.yaw,pitch=p.pitch,
        walking=math.sqrt(p.vel.x*p.vel.x+p.vel.z*p.vel.z),sneaking=p.sneaking,air=p.air,submerged=p.headInWater}
end
local function renderPose(p,anim,slots,selected,hurt)
    local state=pose(p)
    state.phase,state.amount=anim.limbs();state.swing=anim.swingProgress();state.body=anim.bodyYaw()
    local _,_,offSwing=anim.offPose(1);state.offSwing=offSwing
    state.sneak=anim.sneak;state.hurt=hurt.hurtTime>0
    state.held=slots[selected] and slots[selected].id or 0
    state.offHeld=slots[Inv.OFFHAND] and slots[Inv.OFFHAND].id or 0
    local function use(u) return u and {action=u.action,count=u.count,max=u.max} end
    state.use,state.offUse=use(anim.use),use(anim.offUse)
    return state
end
local function applyInventory(data)
    if type(data)~="table" then return end
    if (data.seq or 0)<lastInventorySeq then return end
    lastInventorySeq=data.seq or 0
    Inv.slots=Inv.decode(data.slots);Inv.held=copy(data.held);Inv.grid=copy(data.grid) or {}
    if data.food then Hud.loadFood(data.food) end
    if data.experience then XP.level,XP.total,XP.progress=data.experience.level,data.experience.total,data.experience.progress end
    Anim.use,Anim.offUse=copy(data.use),copy(data.offUse)
    if Anim.offUse then Anim.offUse.stack=Inv.current("off") end
    if data.hurt then Hurt.hurtTime,Hurt.resist=data.hurt.time,data.hurt.resist end
end
function M.serialized()
    local out=copy(M.saved)
    for _,a in pairs(M.actors) do
        out[a.token]={inventory=copy(a.slots),player=pose(a.player),held=copy(a.held),grid=copy(a.grid),
            food=a.hud.saveFood(),experience=copy(a.experience)}
    end
    return out
end
function M.keepChunk(cx,cz)
    if N.state~="host" then return false end
    for _,a in pairs(M.actors) do
        if math.abs(cx-math.floor(a.player.pos.x)//16)<=3 and math.abs(cz-math.floor(a.player.pos.z)//16)<=3 then return true end
    end
    return false
end
function M.closestPlayer(x,y,z,default)
    if N.state~="host" then return default end
    local best=default
    local function distance(p) return (p.pos.x-x)^2+(p.pos.y-y)^2+(p.pos.z-z)^2 end
    local nearest=distance(default)
    for _,a in pairs(M.actors) do
        local d=distance(a.player)
        if a.spawnResolved and d<nearest then nearest=d;best=a.player end
    end
    return best
end
function M.withPlayer(player,fn)
    for _,a in pairs(M.actors) do if a.player==player then return context(a,fn) end end
    return fn()
end
local function joined(id,token)
    local previous
    for oldId,a in pairs(M.actors) do if a.token==token then previous=oldId;break end end
    if previous then
        N.clientDisconnected(previous)
        Net.Kick(previous)
    end
    local saved=token and M.saved[token]
    if not saved then
        local profiles=0
        for _ in pairs(M.saved) do profiles=profiles+1 end
        for _,a in pairs(M.actors) do if not M.saved[a.token] then profiles=profiles+1 end end
        if profiles>=256 then return nil,"This world already stores 256 LAN player profiles." end
        if type(token)~="string" or not token:match("^%-?%d+:%-?%d+$") then
            token=tostring(math.random(0))..":"..tostring(math.random(0))
        end
    end
    local p=P.new()
    local loc=saved and saved.player or pose(P)
    p.spawnAt(loc.x,loc.y,loc.z);p.yaw=loc.yaw or 0;p.pitch=loc.pitch or 0
    local a={player=p,origin={x=p.pos.x,y=p.pos.y,z=p.pos.z},slots=Inv.decode(saved and saved.inventory),grid=copy(saved and saved.grid) or {},
        held=copy(saved and saved.held),selected=1,gridSize=2,token=token,input={forward=0,strafe=0},
        age=0,lastInput=0,tick=0,placeAt=0,anim=Anim.new(),hud=Hud.new(),hurt=Hurt.new(),
        experience=XP.personal(saved and saved.experience and saved.experience.total or 0)}
    a.hud.loadFood(saved and saved.food)
    a.anim.prepare(p,a.slots[1] and a.slots[1].id or 0,1)
    a.spawnResolved=C.remoteReady(p.pos.x,p.pos.z)
    M.actors[id]=a
    return a,token
end
local function left(id,a)
    if a and a.chest then require("chest").closed(a.chest) end
    if a then M.saved[a.token]={inventory=copy(a.slots),player=pose(a.player),held=copy(a.held),grid=copy(a.grid),food=a.hud.saveFood(),experience=copy(a.experience)} end
    M.actors[id]=nil
end
local function snapshot(a)
    local state=require("save").capture(true)
    state.calendar=require("seasoncalendar").snapshot()
    local edits=C.edits
    -- Capture uses JSON keys; the wire uses exact numeric chunk/cell keys.
    local numeric={}
    for key,cells in pairs(edits) do
        local e={};numeric[tonumber(key)]=e;for idx,v in pairs(cells) do e[tonumber(idx)]=v end
    end
    state.edits=nil;state.lanPeers=nil
    state.inventory=copy(a.slots);state.pendingInventory={};state.player=pose(a.player)
    state.player.food=a.hud.saveFood();state.experience=copy(a.experience)
    state.player.ready=a.spawnResolved
    for _,key in ipairs({"drops","pigs","zombies","arrows","snowballs","falling","orbs"}) do state[key]={} end
    return state,numeric
end
local function input(a,d)
    if type(d)~="table" or not finite(d.yaw,1e6) or not finite(d.pitch,91) then return end
    local t={}
    for _,k in ipairs({"forward","strafe"}) do
        if not finite(d[k],1.01) then return end;t[k]=d[k]
    end
    for _,k in ipairs({"jump","sneak","sprintDown","attack","place","cancelUse"}) do t[k]=d[k]==true end
    t.jumpPressed=t.jump and not a.input.jump;t.sprintPressed=t.sprintDown and not a.input.sprintDown
    t.forwardPressed=t.forward>0 and a.input.forward<=0
    a.input=t;a.lastInput=a.age;a.player.yaw=d.yaw%360;a.player.pitch=d.pitch
    if finite(d.selected,10) and d.selected%1==0 and d.selected>=1 then a.selected=d.selected end
end
local function target(a)
    local p=a.player;local ox,oy,oz=p.eye();local dx,dy,dz=p.lookDir()
    local t=p.raycastGrid(5,ox,oy,oz,dx,dy,dz)
    if t then t.hx,t.hy,t.hz=ox+dx*t.dist,oy+dy*t.dist,oz+dz*t.dist end
    return t
end
local function advance(a,dt)
    a.age=a.age+dt;a.tick=a.tick+math.min(dt,.25)
    C.prepareRemote(a.player.pos.x,a.player.pos.z)
    if a.age-a.lastInput>.35 then a.input={forward=0,strafe=0} end
    while a.tick>=.05 do
        a.tick=a.tick-.05
        if not C.remoteReady(a.player.pos.x,a.player.pos.z) then return end
        if not a.spawnResolved then
            a.player.spawnAt(a.player.pos.x,a.player.pos.y,a.player.pos.z);a.spawnResolved=true
        end
        context(a,function()
            local held=Inv.current();local heldId=held and held.id or 0
            Anim.prepare(a.player,heldId,a.selected)
            local motion=copy(a.input)
            if Anim.use or Anim.offUse then
                motion.forward,motion.strafe=motion.forward*.2,motion.strafe*.2
                motion.sprintDown,motion.sprintPressed=false,false;a.player.sprinting=false
            end
            a.player.advance(motion,.05,Hurt.fall,function()
                Anim.simulationTick(a.player,heldId,a.selected,held);Anim.tickOff(Inv.current("off"))
            end)
            Hud.foodTick();Hurt.tick();Anim.present(a.player,.05,1)
            a.player.health=Hud.health;a.player.canCollectExperience=Hud.health>0
            return true
        end)
        local t=target(a)
        if a.input.attack and a.age>=(a.attackAt or 0) then
            local p=a.player;local ox,oy,oz=p.eye();local dx,dy,dz=p.lookDir()
            local zombie=require("zombie").raycast(ox,oy,oz,dx,dy,dz,math.min(3,t and t.dist or 3))
            local pig=not zombie and require("pig").raycast(ox,oy,oz,dx,dy,dz,math.min(3,t and t.dist or 3))
            if zombie or pig then
                a.attackAt=a.age+.5
                context(a,function()
                    if zombie then require("zombie").attack(zombie,a.player,Inv.current())
                    else require("pig").attack(pig,a.player,Inv.current()) end
                    Inv.wearTool();return true
                end)
                t=nil
            end
        end
        if a.input.attack and t and not (a.anim.use or a.anim.offUse) then
            local key=t.x..":"..t.y..":"..t.z..":"..t.id
            if a.mineKey~=key then a.mineKey=key;a.mine=0 end
            a.mine=(a.mine or 0)+.05
            context(a,function()
                local duration=Act.breakTime(t.id)
                if a.mine>=duration then Act.breakBlock(t);a.mine=0;a.mineKey=nil end
            end)
        else a.mine=0;a.mineKey=nil end
        if a.input.cancelUse then
            a.anim.stopUse();a.anim.stopOffUse()
        elseif not a.input.place then
            context(a,function()
                local u=Anim.stopUse() or Anim.stopOffUse()
                if u and u.action=="bow" then Act.releaseBow(u) end
                return true
            end)
        end
        if a.input.place and not a.input.cancelUse and not (a.anim.use or a.anim.offUse) and a.age>=a.placeAt then
            a.placeAt=a.age+.25
            local Ch=require "chest"
            if t and Ch.isChest(t.id) and Ch.canOpen(t.x,t.y,t.z) and not a.chest then
                local group=Ch.group(t.x,t.y,t.z)
                for _,c in ipairs(group) do c.users=c.users+1 end
                a.chest={group=group,rows=#group*3,slots=Ch.view(group),x=t.x,y=t.y,z=t.z};a.window="chest";a.gridSize=2
            elseif t and require("furnace").isFurnace(t.id) then
                a.furnace=require("furnace").at(t.x,t.y,t.z);a.window="furnace";a.gridSize=2
            elseif t and t.id==B.byName.crafting_table.id then a.gridSize=3;a.window="table"
            else context(a,function() Act.rightClick(t,nil,true);return true end) end
        end
        a.input.jumpPressed,a.input.sprintPressed,a.input.forwardPressed=false,false,false
    end
end
local function command(a,kind,d)
    if kind=="cancelUse" then a.anim.stopUse();a.anim.stopOffUse();return true end
    if kind=="close" then
        return context(a,function()
            local function give(s)
                if not s then return end
                local left=Inv.add(s.id,s.n,s.wear)
                if left>0 then require("drops").spawnAtPlayer(s.id,left,s.wear) end
            end
            for i=1,9 do give(Inv.grid[i]);Inv.grid[i]=nil end
            give(Inv.held);Inv.held=nil
            if Inv.chest then require("chest").closed(Inv.chest) end
            Inv.chest,Inv.furnace=nil,nil;Inv.gridSize=2;a.window=nil;return true
        end)
    end
    if kind=="swap" then return context(a,function() Inv.swapOffhand();return true end) end
    if (kind~="click" and kind~="inventory") or type(d)~="table" then return false,"Unknown command." end
    if d.selected~=nil then
        if not finite(d.selected,10) or d.selected%1~=0 or d.selected<1 then return false,"Invalid hotbar slot." end
        a.selected=d.selected
    end
    if a.chest and not require("chest").usable(a.chest,a.player) then a.chest=nil;return false,"Container is out of reach." end
    if a.furnace then
        local f=a.furnace;local p=a.player.pos
        if not require("furnace").isFurnace(W.get(f.x,f.y,f.z)) or
            (p.x-f.x-.5)^2+(p.y-f.y-.5)^2+(p.z-f.z-.5)^2>64 then
            a.furnace=nil;return false,"Container is out of reach."
        end
    end
    return context(a,function()
        if kind=="inventory" then return Inv.netAction(d) end
        return Inv.netClick(d.kind,d.index,d.right==true,d.shift==true)
    end)
end
local function edit(d)
    local key=W.ckey(d.x//16,d.z//16);local cells=C.edits[key] or {};C.edits[key]=cells
    cells[(d.x&15)+(d.z&15)*16+d.y*256]=d.value
    if W.raw(d.x,d.y,d.z)~=nil then
        W.setId(d.x,d.y,d.z,d.value&1023);W.setMeta(d.x,d.y,d.z,d.value>>10)
        require("light").update(d.x,d.y,d.z);W.markDirty(d.x,d.y,d.z)
    end
end
local function capture(actors)
    C.trimRemote(P.pos.x,P.pos.z)
    local out={players={[0]=renderPose(P,Anim,Inv.slots,Inv.selected,Hurt)},inventories={},sky=Sky.save(),
        drops=require("drops").netState(),pigs=require("pig").netState(),zombies=require("zombie").netState(),
        arrows=require("arrows").netState(),snowballs=require("snowballs").netState(),falling=require("falling").netState(),orbs=XP.netState()}
    out.sky.cloudTicks=Sky.cloudTicks;out.calendar=require("seasoncalendar").snapshot()
    for id,a in pairs(actors) do
        out.players[id]=renderPose(a.player,a.anim,a.slots,a.selected,a.hurt);out.inventories[id]=inventory(a)
        out.players[id].ready=a.spawnResolved and C.remoteReady(a.player.pos.x,a.player.pos.z)
        local inv=out.inventories[id]
        if a.chest then
            local slots={}
            for i=1,a.chest.rows*9 do slots[i]=copy(a.chest.slots[i]) end
            inv.chest={x=a.chest.x,y=a.chest.y,z=a.chest.z,rows=a.chest.rows,slots=slots}
        end
        if a.furnace then inv.furnace=copy(a.furnace) end
        inv.gridSize=a.gridSize
    end
    return out
end
local function state(d,id)
    if type(d)~="table" then return end
    for key,p in pairs(d.players or {}) do
        if key==id then
            M.awaitHost=p.ready~=true
            P.air,P.headInWater=p.air,p.submerged
            local dx,dy,dz=p.x-P.pos.x,p.y-P.pos.y,p.z-P.pos.z
            if p.ready and dx*dx+dy*dy+dz*dz>1 then P.spawnAt(p.x,p.y,p.z) end
        else
            local old=M.remote[key];M.remote[key]=p
            p.model=old and old.model;p.prev=old;p.age=0
        end
    end
    if not d.partialPlayers then
        for key in pairs(M.remote) do if not d.players[key] then M.removePlayer(key) end end
    end
    local inv=d.inventories and d.inventories[id]
    if inv and (inv.seq or 0)>=lastInventorySeq then
        applyInventory(inv)
        if Inv.lanCloseSeq and (inv.seq or 0)<Inv.lanCloseSeq then return end
        Inv.lanCloseSeq=nil
        if inv.chest then
            local v=inv.chest;v.group={};v.title=v.rows==6 and "Large Chest" or "Chest"
            if not Inv.screenOpen then Inv.openChest(v) else Inv.chest=v end
        elseif inv.furnace then
            if not Inv.screenOpen then Inv.openFurnace(inv.furnace) else Inv.furnace=inv.furnace end
        elseif inv.gridSize==3 and not Inv.screenOpen then Inv.toggleScreen(3)
        elseif (Inv.chest or Inv.furnace) and Inv.screenOpen then Inv.toggleScreen()
        end
    end
    if d.sky then
        if d.calendar then require("seasoncalendar").applyNetwork(d.calendar) end
        Sky.ticks=d.sky.ticks;Sky.cloudTicks=d.sky.cloudTicks or Sky.cloudTicks
        require("weather").load(d.sky.weather)
    end
    if d.drops then require("drops").netSync(d.drops) end
    if d.pigs then require("pig").netSync(d.pigs) end
    if d.zombies then require("zombie").netSync(d.zombies) end
    if d.arrows then require("arrows").netSync(d.arrows) end
    if d.snowballs then require("snowballs").netSync(d.snowballs) end
    if d.falling then require("falling").netSync(d.falling) end
    if d.orbs then XP.netSync(d.orbs) end
end
function M.removePlayer(id)
    local p=M.remote[id]
    if p and p.model then DestroyObject(p.model.root) end
    M.remote[id]=nil
end
function M.present(dt)
    for id,a in pairs(M.actors) do
        local p=renderPose(a.player,a.anim,a.slots,a.selected,a.hurt);p.model=M.remote[id] and M.remote[id].model;p.age=0;M.remote[id]=p
    end
    for _,p in pairs(M.remote) do
        p.age=(p.age or 0)+dt
        require("coopavatar").present(p,dt)
        p.prev=nil
    end
end
function M.pickup(e,take)
    if N.state~="host" then return end
    for _,a in pairs(M.actors) do
        if e.index and require("drops").canPickup(e,a.player) then
            context(a,function() take(e,a.player,Inv);return true end)
        end
    end
end
function M.localInput()
    local d=copy(M.input);d.yaw=P.yaw;d.pitch=P.pitch;d.selected=Inv.selected
    local paused=require("menu").active or Inv.screenOpen or require("chat").isOpen()
    if paused then d.forward,d.strafe,d.jump,d.sprintDown=0,0,false,false end
    d.attack=not paused and IsActionDown("Break");d.place=not paused and IsActionDown("Place")
    d.cancelUse=paused
    return d
end
function M.configure(enter,closed)
    N.setup{joined=joined,left=left,snapshot=snapshot,input=input,advance=advance,command=command,
        inventory=inventory,capture=capture,state=state,edit=edit,
        inventorySignature=function(inv)
            local parts={}
            local function walk(t)
                if type(t)~="table" then parts[#parts+1]=tostring(t);return end
                local keys={};for k in pairs(t) do keys[#keys+1]=k end
                table.sort(keys,function(a,b)return tostring(a)<tostring(b) end)
                parts[#parts+1]="{";for _,k in ipairs(keys) do parts[#parts+1]=tostring(k);walk(t[k]) end;parts[#parts+1]="}"
            end
            for _,k in ipairs({"slots","held","grid","gridSize","seq","chest"}) do walk(inv[k]) end
            if inv.furnace then
                for _,k in ipairs({"x","y","z","slots"}) do walk(inv.furnace[k]) end
            end
            return table.concat(parts,"|")
        end,
        personalSnapshot=function(inv)
            local out={seq=inv.seq,food=inv.food,experience=inv.experience,use=inv.use,offUse=inv.offUse,hurt=inv.hurt}
            if inv.furnace then out.furnace={cook=inv.furnace.cook,burn=inv.furnace.burn,burnMax=inv.furnace.burnMax} end
            return out
        end,
        personalState=function(d)
            if (d.seq or 0)<lastInventorySeq then return end
            if d.food then Hud.loadFood(d.food) end
            if d.experience then XP.level,XP.total,XP.progress=d.experience.level,d.experience.total,d.experience.progress end
            Anim.use,Anim.offUse=copy(d.use),copy(d.offUse)
            if Anim.offUse then Anim.offUse.stack=Inv.current("off") end
            if d.hurt then Hurt.hurtTime,Hurt.resist=d.hurt.time,d.hurt.resist end
            if d.furnace and Inv.furnace then for k,v in pairs(d.furnace) do Inv.furnace[k]=v end end
        end,
        roster=function(ids,id)
            local seen={};for _,key in ipairs(ids) do seen[key]=true end
            for key in pairs(M.remote) do if not seen[key] then M.removePlayer(key) end end
        end,
        entity=function(category,record)
            local module=({drops="drops",pigs="pig",zombies="zombie",arrows="arrows",snowballs="snowballs",falling="falling",orbs="experience"})[category]
            if module then require(module).netSync({record},true) end
        end,
        removeEntity=function(category,id)
            local module=({drops="drops",pigs="pig",zombies="zombie",arrows="arrows",snowballs="snowballs",falling="falling",orbs="experience"})[category]
            if module then require(module).netRemove(id) end
        end,
        enter=function(data)
            data.seed=math.tointeger(tonumber(data.seed))
            if not data.seed then return false,"Invalid host world seed." end
            M.awaitHost=not (data.player and data.player.ready)
            if data.calendar then require("seasoncalendar").applyNetwork(data.calendar) end
            return enter(data)
        end,closed=closed,
        result=function(d) applyInventory(d.inventory);if not d.ok and d.reason then require("chat").add(d.reason) end end,
        localInput=M.localInput,present=M.present,removePlayer=M.removePlayer,
        chat=function(text) require("chat").add(text) end}
end
return M
