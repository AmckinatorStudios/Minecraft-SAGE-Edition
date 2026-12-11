-- Code-only session UI. Saved server bookmarks are deliberately untouched.
local Gui=require "gui"
local N=require "coop"
local M={}
function M.build(Menu,newScreen,backdrop)
    local s=newScreen("multiplayer",70);backdrop(s)
    local heading=Gui.label(s.root,"Мультиплеер","center")
    local hint=Gui.label(s.root,"Код от хоста в той же локальной сети","center",Gui.GRAY)
    local field=Gui.field(s.root,"",128)
    local note=Gui.label(s.root,"","center",Gui.GRAY)
    local function connect()
        if N.status() then return end
        local ok,err=Menu.onJoinLan(field.text())
        note.set(ok and N.status() or err)
    end
    local join=s.button("Подключиться",connect)
    local back=s.button("Назад",function() N.cancel();field.el.text="";Menu.go("title") end)
    s.confirm=connect;s.back=back.onClick
    function s.onOpen() field.el.text="";note.set("");field.focus() end
    function s.tick()
        local busy=N.status()
        join.enable(not busy and require("coopcode").normalize(field.text())~=nil)
        if busy then note.set(busy) end
        -- The focused field consumes gameplay actions. UI confirmation reads the
        -- physical UI key edge and returns before MenuConfirm can run again.
        if not busy and (input.SourcePressed("ENTER") or input.SourcePressed("KP_ENTER")) then
            connect();return true
        end

    end
    function s.layout(W,H)
        s.layoutBack(W,H)
        heading.place(W/2,24,W)
        hint.place(W/2,H/2-48,W-12)
        field.place(W/2-100,H/2-27,200)
        note.place(W/2,H/2+1,W-12)
        join.place(W/2-100,H/2+24,200);back.place(W/2-100,H/2+48,200)
    end
    local share=newScreen("lanShare",70);backdrop(share)
    local title=Gui.label(share.root,"Мир открыт для сети","center")
    local code=Gui.label(share.root,"","center")
    local shareNote=Gui.label(share.root,"Передайте код игрокам в локальной сети","center",Gui.GRAY)
    local copy=share.button("Копировать",function()
        local value=N.code()
        shareNote.set(value and input.CopyText(value) and "Код передан в буфер Windows" or "Не удалось скопировать код")
    end)
    local done=share.button("Назад",function() Menu.go("pause") end)
    local close=share.button("Закрыть доступ",function() N.stop();Menu.go("pause") end)
    share.back=done.onClick
    function share.onOpen()
        code.set(N.code() or "Доступ закрыт")
        shareNote.set("Передайте код игрокам в локальной сети")
        copy.enable(N.code()~=nil)
    end
    function share.layout(W,H)
        share.layoutBack(W,H)
        title.place(W/2,24,W);code.place(W/2,H/2-40,W)
        shareNote.place(W/2,H/2-20,W-10)
        copy.place(W/2-100,H/2+4,200);done.place(W/2-100,H/2+28,200);close.place(W/2-100,H/2+52,200)
    end
    local un=newScreen("serverUnavailable",70);backdrop(un)
    local message=Gui.label(un.root,"Мир недоступен","center")
    function un.message(text) message.set(text) end
    local retry=un.button("Назад",function() N.cancel();Menu.go("multiplayer") end)
    un.back=retry.onClick;un.confirm=retry.onClick
    function un.layout(W,H)
        un.layoutBack(W,H);message.place(W/2,H/2-22,W-12);retry.place(W/2-100,H/2+20,200)
    end
end
return M
