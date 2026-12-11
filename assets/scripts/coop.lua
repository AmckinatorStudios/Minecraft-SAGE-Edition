-- LAN session protocol for Snow R33. The adapter owns all game simulation.
local M={PROTOCOL="sagecraft/SnowR33/lan3",PORT=47777,state="offline",revision=0}
local A,peers,clock,elapsed,sequence={}, {},0,0,0
local snapshot,token,pending,ownId=nil,nil,{},-1
local Code=require "coopcode"
local sessionCode,requestedCode
local searchAt,authWindow,authFailures=0,0,0
local connectAddress
local stateTick,worldReadySent=0,false
local playerTicks,entityTicks,removed,removedFirst={},{},{},1
local rosterTick,personalTick,environmentTick,latestTick=0,0,0,0
local categories={"drops","pigs","zombies","arrows","snowballs","falling","orbs"}
local Pages=require "coopsnapshot"
local function available() return Net and Net.Available and Net.Available() and type(Net.SendLatest)=="function" and type(Net.SendLatestTo)=="function" end
function M.available() return available() end
function M.guest() return M.state=="searching" or M.state=="connecting" or M.state=="syncing" or M.state=="guest" or M.state=="closing" end
function M.active() return M.state~="offline" end
function M.setup(adapter) A=adapter end
local function fail(reason)
    local wasGuest=M.guest()
    Net.Stop(); M.state=wasGuest and "closing" or "offline"; peers={}; snapshot=nil; pending={};requestedCode=nil;sessionCode=nil
    if wasGuest and A.closed then A.closed(reason) end
    return false,reason
end
function M.stop()
    for id,p in pairs(peers) do
        if p.actor and A.left then A.left(id,p.actor) end
        if A.removePlayer then A.removePlayer(id) end
    end
    if Net and Net.Available and Net.Available() then Net.Stop() end
    M.state="offline";peers={};pending={};worldReadySent=false;stateTick=0;sessionCode=nil;requestedCode=nil;snapshot=nil
    playerTicks,entityTicks,removed,removedFirst={},{},{},1
    rosterTick,personalTick,environmentTick,latestTick=0,0,0,0
end
function M.open(name,port)
    if not available() then return false,"LAN needs a current SAGE Player; networking is unavailable in this session." end
    if M.active() then return false,"A LAN session is already active." end
    if not Net.Host(port or M.PORT,7,M.PROTOCOL,true) then return false,"Could not open the LAN port." end
    sessionCode=Code.create()
    if not Net.Advertise(M.PROTOCOL,Code.public(sessionCode)) then Net.Stop();sessionCode=nil;return false,"Не удалось открыть мир для сети." end
    M.state="host";M.revision=0;clock=0;peers={};authWindow=0;authFailures=0
    return true,"Мир открыт для сети"
end
function M.address(address)
    if type(address)~="string" then return end
    local ip,p=address:match("^(%d+%.%d+%.%d+%.%d+):(%d+)$")
    if not ip then ip=address:match("^(%d+%.%d+%.%d+%.%d+)$");p=M.PORT end
    if not ip then return end
    local a={};for n in ip:gmatch("%d+") do a[#a+1]=tonumber(n) end
    if #a~=4 then return end
    for _,n in ipairs(a) do if n>255 then return end end
    p=tonumber(p)
    if not p or p<1 or p>65535 then return end
    if not (a[1]==10 or a[1]==127 or a[1]==192 and a[2]==168 or
        a[1]==172 and a[2]>=16 and a[2]<=31 or a[1]==169 and a[2]==254) then return end
    return ip,p
end
function M.code() return M.state=="host" and sessionCode and Code.display(sessionCode) or nil end
function M.cancel()
    if M.state=="searching" or M.state=="connecting" or M.state=="syncing" then M.stop() end
end
function M.joinCode(value)
    if not available() then return false,"Сеть недоступна в этой сессии." end
    if M.state=="host" or M.state=="guest" then return false,"Сессия уже открыта." end
    local code=Code.normalize(value)
    if not code then return false,"Проверьте код: 16 букв и цифр." end
    M.stop();requestedCode=code
    if not Net.Discover(M.PROTOCOL) then M.stop();return false,"Не удалось начать поиск в локальной сети." end
    M.state="searching";clock=0;elapsed=0;searchAt=0
    return true
end
function M.status()
    return ({searching="Ищем мир в локальной сети…",connecting="Подключаемся…",syncing="Получаем мир…"})[M.state]
end
connectAddress=function(address)
    local ip,port=M.address(address)
    if not ip then return fail("Мир недоступен в локальной сети.") end
    if HasSave and HasSave("lan_identity") then
        local ok,data=pcall(LoadGame,"lan_identity")
        token=ok and type(data)=="table" and data.token or nil
    end
    if type(token)~="string" or not token:match("^%-?%d+:%-?%d+$") or #token>96 then
        token=tostring(math.random(0))..":"..tostring(math.random(0))
        if SaveGame then
            local ok,saved=pcall(SaveGame,"lan_identity",{token=token},{version=1,compress=false})
            if not ok or not saved then return fail("Не удалось сохранить профиль игрока.") end
        end
    end
    if not Net.Connect(ip,port,M.PROTOCOL) then return fail("Не удалось подключиться к миру.") end
    M.state="connecting";clock=0;elapsed=0;sequence=0;pending={}
    return true
end
function M.discover()
    if not available() then return false end
    return Net.Discover(M.PROTOCOL)
end
function M.discovered() return available() and Net.Discovered() or {} end
local function enqueue(p,kind,data)
    if #p.queue-p.first>=2048 then Net.Kick(p.id);M.clientDisconnected(p.id);return false end
    p.queue[#p.queue+1]={kind,data};return true
end
local function send(id,kind,data)
    local ok,accepted=pcall(Net.SendTo,id,"sc1/"..kind,data,true)
    if not ok then Net.Kick(id);M.clientDisconnected(id);return false end
    return accepted
end
local function broadcast(kind,data)
    for _,p in pairs(peers) do if p.ready then enqueue(p,kind,data) end end
end
function M.connected()
    if M.state~="connecting" then return end
    M.state="syncing";ownId=Net.ClientId();elapsed=0
    Net.Send("sc1/hello",{protocol=M.PROTOCOL,token=token,invite=requestedCode},true)
end
function M.clientConnected(id)
    if M.state=="host" then peers[id]={id=id,first=1,queue={},deadline=clock+10,budget=0,entityIds={}} end
end
function M.clientDisconnected(id)
    local p=peers[id]
    if p and A.left then A.left(id,p.actor) end
    peers[id]=nil
    if A.removePlayer then A.removePlayer(id) end
end
function M.disconnected()
    if M.guest() then fail(Net.DisconnectReason()~="" and Net.DisconnectReason() or "Connection to host lost.") end
end
function M.changed(x,y,z,value)
    if M.state~="host" then return end
    M.revision=M.revision+1
    broadcast("edit",{revision=M.revision,x=x,y=y,z=z,value=value})
end
function M.command(kind,data)
    if M.state~="guest" or #pending>=128 then return false end
    sequence=sequence+1
    pending[#pending+1]={seq=sequence,kind=kind,data=data}
    return true,sequence
end
function M.chat(text)
    if not M.active() then return false end
    if type(text)~="string" or #text<1 or #text>256 or text:find("[%c]") or not utf8.len(text) then return true end
    if M.state=="host" then
        local line="<Host> "..text; A.chat(line);broadcast("chat",line)
    elseif M.state=="guest" then M.command("chat",text) end
    return true
end
local function welcome(p,request)
    if p.ready or type(request)~="table" or request.protocol~=M.PROTOCOL then return end
    p.attempts=(p.attempts or 0)+1
    if clock-authWindow>=60 then authWindow=clock;authFailures=0 end
    if p.rejectAt then return end
    if authFailures>=20 or p.attempts>2 or request.invite~=sessionCode then
        authFailures=authFailures+1
        enqueue(p,"error",authFailures>=20 and "Слишком много попыток. Подождите минуту." or "Неверный или устаревший код.")
        p.rejectAt=clock+.5;return
    end
    local ok,actor,identity=pcall(A.joined,p.id,type(request.token)=="string" and request.token:sub(1,96) or nil)
    if not ok or not actor then
        enqueue(p,"error",ok and identity or "Host could not initialize this player.")
        p.deadline=clock+3;return
    end
    p.actor,p.lastSeq,p.ready=actor,0,true
    local ok,state,edits=pcall(A.snapshot,actor)
    if not ok then Net.Kick(p.id);M.clientDisconnected(p.id);return end
    p.snapshot=Pages.producer(state,edits,M.revision,identity)
end
function M.message(name,data,sender)
    if type(name)~="string" or name:sub(1,4)~="sc1/" then return end
    local kind=name:sub(5)
    if M.state=="host" then
        local p=peers[sender]; if not p then return end
        if kind=="hello" then welcome(p,data);return end
        if not p.ready then return end
        if kind=="ready" then p.worldReady=true;return end
        p.budget=p.budget+1
        if p.budget>180 then Net.Kick(sender);M.clientDisconnected(sender);return end
        if kind=="input" then A.input(p.actor,data);return end
        if kind~="command" or type(data)~="table" or type(data.seq)~="number" or
            data.seq%1~=0 or data.seq~=p.lastSeq+1 or type(data.kind)~="string" then return end
        p.lastSeq=data.seq
        p.actor.commandSeq=p.lastSeq
        if data.kind=="chat" then
            local t=data.data
            if type(t)=="string" and #t>0 and #t<=256 and not t:find("[%c]") and utf8.len(t) then
                local line="<Player "..sender.."> "..t;A.chat(line);broadcast("chat",line)
            end
        else
            local ok,reason=A.command(p.actor,data.kind,data.data)
            enqueue(p,"result",{seq=data.seq,ok=ok==true,reason=reason,inventory=A.inventory(p.actor)})
        end
        return
    end
    if not M.guest() or sender~=0 then return end
    if kind=="error" and type(data)=="string" then return fail(data:sub(1,200)) end
    if kind=="begin" and M.state=="syncing" and not snapshot and type(data)=="table" then
        if type(data.revision)~="number" then return fail("Invalid world snapshot.") end
        snapshot=data;snapshot.state={};snapshot.edits={};snapshot.cells=0;elapsed=0;return
    end
    if kind=="base" and snapshot and M.state=="syncing" then
        local ok=pcall(Pages.apply,snapshot,data)
        if not ok then return fail("Invalid world state page.") end
        elapsed=0;return
    end
    if kind=="page" and snapshot and M.state=="syncing" then
        if type(data)~="table" or #data>128 then return fail("Invalid world snapshot page.") end
        for _,cell in ipairs(data) do
            snapshot.cells=snapshot.cells+1
            if snapshot.cells>Pages.MAX_EDITS then return fail("World snapshot edit limit exceeded.") end
            if type(cell)~="table" or type(cell[1])~="number" or type(cell[2])~="number" or type(cell[3])~="number" then
                return fail("Invalid world snapshot cell.")
            end
            local cells=snapshot.edits[cell[1]] or {};snapshot.edits[cell[1]]=cells;cells[cell[2]]=cell[3]
        end
        elapsed=0;return
    end
    if kind=="end" and snapshot and M.state=="syncing" then
        if type(data)~="table" or data.revision~=snapshot.revision then return fail("Incomplete world snapshot.") end
        snapshot.state.edits=snapshot.edits
        local ok,err=A.enter(snapshot.state)
        if not ok then return fail(err or "Could not load the host world.") end
        M.revision=snapshot.revision;token=snapshot.token;snapshot=nil;requestedCode=nil;M.state="guest"
        if SaveGame then SaveGame("lan_identity",{token=token},{version=1,compress=false}) end
        return
    end
    if M.state~="guest" then return end
    if kind:sub(1,2)=="p/" and type(data)=="table" then
        local tick,id=data.tick,data.id
        if type(tick)~="number" or type(id)~="number" or tick<latestTick-300 or tick<=(playerTicks[id] or -1) then return end
        latestTick=math.max(latestTick,tick);playerTicks[id]=tick
        A.state({players={[id]=data.player},partialPlayers=true},ownId);return
    end
    if kind:sub(1,2)=="e/" and type(data)=="table" then
        local tick=data.tick;local key=tostring(data.category)..":"..tostring(data.id)
        if type(tick)~="number" or tick<latestTick-300 or tick<=(entityTicks[key] or -1) then return end
        latestTick=math.max(latestTick,tick);entityTicks[key]=tick
        if A.entity then A.entity(data.category,data.record) end
        return
    end
    if kind=="remove" and type(data)=="table" then
        local key=tostring(data.category)..":"..tostring(data.id)
        if data.tick<(entityTicks[key] or -1) then return end
        entityTicks[key]=data.tick
        if A.removeEntity then A.removeEntity(data.category,data.id) end
        removed[#removed+1]={key=key,tick=data.tick}
        while #removed-removedFirst>=2048 do
            local old=removed[removedFirst];removed[removedFirst]=false;removedFirst=removedFirst+1
            if entityTicks[old.key]==old.tick then entityTicks[old.key]=nil end
        end
        if removedFirst>4096 then
            local compact={};for i=removedFirst,#removed do compact[#compact+1]=removed[i] end
            removed,removedFirst=compact,1
        end
        return
    end
    if kind=="roster" and type(data)=="table" and data.tick>rosterTick then
        rosterTick=data.tick;if A.roster then A.roster(data.ids,ownId) end;return
    end
    if kind=="environment" and type(data)=="table" and data.tick>environmentTick then
        environmentTick=data.tick;A.state({players={},partialPlayers=true,sky=data.sky,calendar=data.calendar},ownId);return
    end
    if kind=="personal" and type(data)=="table" and data.tick>personalTick then
        personalTick=data.tick;if A.personalState then A.personalState(data) end;return
    end
    if kind=="inventory" then A.state({players={},partialPlayers=true,inventories={[ownId]=data}},ownId);return end
    if kind=="edit" then
        if type(data)~="table" or data.revision~=M.revision+1 then return fail("World revision mismatch. Reconnect to the host.") end
        A.edit(data);M.revision=data.revision
    elseif kind=="state" then A.state(data,ownId)
    elseif kind=="result" then A.result(data)
    elseif kind=="chat" and type(data)=="string" then A.chat(data)
    end
end
function M.tick(dt,ready)
    if not M.active() or M.state=="closing" then return end
    clock=clock+dt;elapsed=elapsed+dt
    if M.state=="searching" then
        -- Wait for the whole response window: never choose arbitrarily between colliding public IDs.
        if elapsed>=3.25 then
            local found={}
            for _,world in ipairs(Net.Discovered()) do
                if world.name==Code.public(requestedCode) then found[#found+1]=world end
            end
            if #found==0 then return fail("Мир не найден. Проверьте код и локальную сеть.") end
            if #found>1 then return fail("Найдено несколько миров с этим кодом. Попросите хоста открыть мир заново.") end
            return connectAddress(found[1].address)
        end
        return
    end
    if M.state=="connecting" or M.state=="syncing" then
        if elapsed>30 then fail("Timed out while joining the LAN world.") end
        return
    end
    if M.state=="guest" then
        if not Net.IsConnected() then return M.disconnected() end
        if ready and not worldReadySent and Net.Send("sc1/ready",{},true) then worldReadySent=true end
        if pending[1] and Net.Send("sc1/command",pending[1],true) then table.remove(pending,1) end
        if elapsed>=.05 and ready then elapsed=0;Net.SendLatest("sc1/input",A.localInput()) end
        if ready and A.present then A.present(dt) end
        return
    end
    for id,p in pairs(peers) do
        if p.rejectAt and clock>p.rejectAt or not p.ready and clock>p.deadline then Net.Kick(id);M.clientDisconnected(id)
        else
            for _=1,4 do
                if p.snapshot then
                    if not p.snapshotCurrent then
                        local ok,kind,data=coroutine.resume(p.snapshot)
                        if not ok then Net.Kick(id);M.clientDisconnected(id);break end
                        if kind then p.snapshotCurrent={kind,data} else p.snapshot=nil end
                    end
                    if p.snapshotCurrent then
                        if not send(id,p.snapshotCurrent[1],p.snapshotCurrent[2]) then break end
                        p.snapshotCurrent=nil
                    end
                end
                if not p.snapshot then
                    local msg=p.queue[p.first]
                    if not msg or not send(id,msg[1],msg[2]) then break end
                    p.queue[p.first]=false;p.first=p.first+1
                end
            end
            if p.first>#p.queue then p.queue={};p.first=1 end
            if ready and p.ready then A.advance(p.actor,dt) end
        end
    end
    if elapsed>=.1 and ready then
        elapsed=0
        stateTick=stateTick+1
        local actors={}
        for id,p in pairs(peers) do p.budget=0;if p.ready then actors[id]=p.actor end end
        local state=A.capture(actors)
        local ids={};for id in pairs(state.players or {}) do ids[#ids+1]=id end
        for id,p in pairs(peers) do if p.ready and not p.snapshot and p.first>#p.queue then
            for playerId,player in pairs(state.players or {}) do
                if p.worldReady or playerId==id then
                    Net.SendLatestTo(id,"sc1/p/"..playerId,{tick=stateTick,id=playerId,player=player})
                end
            end
            if p.worldReady then Net.SendLatestTo(id,"sc1/roster",{tick=stateTick,ids=ids}) end
            local inv=state.inventories and state.inventories[id]
            if inv and A.inventorySignature then
                local signature=A.inventorySignature(inv)
                if signature~=p.inventorySignature and send(id,"inventory",inv) then p.inventorySignature=signature end
                local personal=A.personalSnapshot(inv);personal.tick=stateTick
                Net.SendLatestTo(id,"sc1/personal",personal)
            end
            if stateTick%2==0 then
                if state.sky then Net.SendLatestTo(id,"sc1/environment",{tick=stateTick,sky=state.sky,calendar=state.calendar}) end
                if p.worldReady then
                    local present={}
                    for _,category in ipairs(categories) do
                        for _,record in ipairs(state[category] or {}) do
                            local entityId=record.netid or record.key or record.id
                            local key=category..":"..entityId;present[key]={category=category,id=entityId}
                            Net.SendLatestTo(id,"sc1/e/"..category.."/"..entityId,{tick=stateTick,category=category,id=entityId,record=record})
                        end
                    end
                    for key,entity in pairs(p.entityIds) do
                        if not present[key] then enqueue(p,"remove",{tick=stateTick,category=entity.category,id=entity.id}) end
                    end
                    p.entityIds=present
                end
            end
        end end
    end
    if ready and A.present then A.present(dt) end
end
return M
