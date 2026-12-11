-- ---------------------------------------------------------------------------
-- chat.lua — чат Minecraft Java 1.7.10 (GuiNewChat + GuiChat), только текст.
--
-- Строки — снизу слева: GuiIngame сдвигает чат на (высота − 48), GuiNewChat
-- рисует от (2, 20) вверх по 9 пикселей: под каждой строкой — чёрная полоса
-- шириной chatWidth + 4 с альфой «непрозрачность / 2», текст белый с тенью.
--   ширина  = floor(280·chatWidth + 40)       (по умолчанию 320)
--   высота  = floor(160·chatHeight + 20)      (открыт 1.0 -> 180, 20 строк;
--             закрыт 0.44366196 -> 90, 10 строк); строк = высота / 9
-- Сообщение режется по ширине floor(ширина / chatScale) в пикселях шрифта
-- (ширины символов — по картинке ascii.png, как у FontRenderer): по
-- последнему пробелу, а длинное слово — по символам. Строка видна 200 тиков
-- закрытым чатом: непрозрачность ((1 − возраст/200)·10, до 1)², то есть
-- полная 180 тиков и гаснет за последние 20. Открытый чат — всё, без
-- таймера, с прокруткой. История — 100 сообщений и 100 строк.
--
-- Поле ввода (GuiChat): T, полоса 0x80000000 от (2, H−14) до (W−2, H−2),
-- текст с x = 4 без фона поля, мигающий «_», до 100 символов. Enter —
-- отправить (непустое) и закрыть, Esc — закрыть, ↑/↓ — отправленные раньше,
-- колесо и PageUp/PageDown — прокрутка. Команд нет — только переписка.
-- ---------------------------------------------------------------------------
local U = require "ui"

local C = {}

C.width = 1.0                 -- chatWidth
C.scale = 1.0                 -- chatScale
C.heightFocused = 1.0         -- chatHeightFocused
C.heightUnfocused = 0.44366196
C.opacity = 1.0               -- chatOpacity
C.name = "Player"             -- имя игрока в сообщениях: <имя> текст

local S = U.HUD
local MAX_LINES, MAX_INPUT = 100, 100
local drawn = {}              -- визуальные строки, [1] — самая новая (низ)
local messages = {}           -- исходные сообщения
local sent = {}               -- отправленное игроком (для ↑/↓)
local pending = {}
local counter, acc = 0, 0     -- updateCounter (тики)
local rows, bar, field = {}, nil, nil
local open, scroll, histIdx, justOpened = false, 0, 0, false
local root

-- --- Ширина текста: символы шрифта-картинки ---------------------------------

local widths = require "font_metrics"
local function advance(cp) return widths[cp] or widths[63] or 6 end

local function validText(s)
    local _, invalid = utf8.len(s)
    while invalid do
        s = s:sub(1, invalid - 1) .. "?" .. s:sub(invalid + 1)
        _, invalid = utf8.len(s)
    end
    return s
end

function C.textWidth(s)
    local w = 0
    for _, cp in utf8.codes(validText(s)) do w = w + advance(cp) end
    return w
end

function C.wrap(s, maxw)
    s = validText(s)
    local out = {}
    while #s > 0 do
        local w, nextStart, lastSpace = 0, #s + 1, nil
        for pos, cp in utf8.codes(s) do
            if cp == 32 then lastSpace = pos end
            w = w + advance(cp)
            if w > maxw then
                nextStart = pos > 1 and pos or (utf8.offset(s, 2) or #s + 1)
                break
            end
        end
        if nextStart <= #s and lastSpace and lastSpace > 1 then nextStart = lastSpace end
        out[#out + 1] = s:sub(1, nextStart - 1):gsub(" +$", "")
        s = s:sub(nextStart):gsub("^ +", "")
    end
    return out
end

function C.widthPx() return math.floor(C.width * 280 + 40) end
local function heightPx(h) return math.floor(h * 160 + 20) end
function C.lineCount() return heightPx(open and C.heightFocused or C.heightUnfocused) // 9 end

-- --- Сообщения ----------------------------------------------------------------

-- Сообщение в чат (printChatMessage). Показывается со следующего кадра: снимок
-- экрана по F2 выходит без своей же надписи.
function C.add(text)
    pending[#pending + 1] = text
end

local function push(text, width)
    table.insert(messages, 1, text)
    if #messages > MAX_LINES then messages[#messages] = nil end
    local parts = C.wrap(text, width)
    for _, line in ipairs(parts) do
        table.insert(drawn, 1, {text = line, at = counter})
        -- Открытый и прокрученный чат держит место: новое не сбивает чтение.
        if open and scroll > 0 then scroll = scroll + 1 end
    end
    while #drawn > MAX_LINES do drawn[#drawn] = nil end
end

-- --- Построение -------------------------------------------------------------

function C.init()
    root = U.screen("Chat", 6)
    for i = 1, 20 do
        local bg = U.fill(root, "Chat Back " .. i, "top_left", 0, 0, 10, 10, Vec4(0, 0, 0, 0))
        local tx = U.label(root, "Chat " .. i, "top_left", 0, 0, 10, 10, "", 1)
        tx.pad = 0
        bg.visible, tx.visible = false, false
        rows[i] = {bg = bg, text = tx}
    end
    bar = U.fill(root, "Chat Input Back", "top_left", 0, 0, 10, 10, Vec4(0, 0, 0, 0x80 / 255))
    -- Поле — движка (символы, клавиши), но невидимое: текст с мигающим «_»
    -- рисует своя надпись, как GuiTextField без фона.
    field = ui.field{parent = root, name = "Chat Field", anchor = "top_left", w = 10, h = 10,
                     color = Vec4(0, 0, 0, 0), text = "", max = MAX_INPUT, font = U.FONT, size = 16,
                     text_color = Vec4(0.88, 0.88, 0.88, 1), shadow_offset = 2, pad = 2 * S}
    bar.visible, field.visible = false, false
end

local hudVisible = true
function C.setHudVisible(on)
    hudVisible = on
    if root then U.show(root, on or open) end
end

function C.isOpen() return open end

function C.openChat()
    if open then return end
    open, scroll, histIdx, justOpened = true, 0, #sent + 1, true
    if root then U.show(root, true) end
    field.text = ""
    field.visible, bar.visible = true, true
    field.focused = true
    SetMouseCaptured(false)
    if input.DiscardUiInput then input.DiscardUiInput() else input.ReleaseAll() end
end

local function close()
    open, scroll = false, 0
    if root then U.show(root, hudVisible) end
    C.justClosed = true          -- Esc этого кадра — чату, а не меню паузы
    field.focused = false
    field.text = ""
    field.visible, bar.visible = false, false
    SetMouseCaptured(true)
    if input.DiscardUiInput then input.DiscardUiInput() else input.ReleaseAll() end
end
C.close = close

-- Public entry point used by the chat field and its regression test.
function C.submit(t)
    local text=t:match("^%s*(.-)%s*$")
    if require("coop").chat(text) then return true end
    local command,args=text:match("^/(%S+)%s*(.*)$")
    command=command and command:lower()
    if command=="fly" then
        if args~="" then C.add("Use /fly.");return false end
        local player=require "player"
        local flying=player.setFlying(not player.flying)
        C.add(flying and "Flight on." or "Flight off.")
        return true
    end
    if command=="snow" then
        local weather=require "weather"
        local mode=args:lower()
        if not weather.setSnowMode(mode) then
            C.add("Use /snow on, /snow off or /snow auto.")
            return false
        end
        require("precipitation").reset()
        local labels={on="Snowfall on.",off="Snowfall off.",auto="Snowfall: automatic weather."}
        C.add(labels[mode])
        return true
    end
    C.add("<" .. C.name .. "> " .. text)
end

local function send()
    local t = (field.text or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if #t > 0 then
        sent[#sent + 1] = t
        if #sent > MAX_LINES then table.remove(sent, 1) end
        C.submit(t)
    end
    close()
end

local function scrollBy(n)
    local maxScroll = math.max(0, #drawn - C.lineCount())
    scroll = math.max(0, math.min(maxScroll, scroll + n))
end

-- Клавиши открытого чата; true — чат перехватил ввод.
local function keys()
    if justOpened then
        -- Буква T, которой открыли чат, в поле не попадает.
        justOpened = false
        field.text = ""
    end
    if Input.is_key_pressed("Escape") then close(); return end
    if Input.is_key_pressed("Enter") or Input.is_key_pressed("KP_Enter") then send(); return end
    if Input.is_key_pressed("Up") and histIdx > 1 then
        histIdx = histIdx - 1
        field.text = sent[histIdx]
    elseif Input.is_key_pressed("Down") and histIdx <= #sent then
        histIdx = histIdx + 1
        field.text = sent[histIdx] or ""
    end
    local page = C.lineCount() - 1
    if Input.is_key_pressed("PageUp") then scrollBy(page) end
    if Input.is_key_pressed("PageDown") then scrollBy(-page) end
    local wheel = GetScrollDelta()
    if wheel ~= 0 then
        local n = wheel > 0 and 1 or -1
        if not (Input.is_key_down("LeftShift") or Input.is_key_down("Shift")) then n = n * 7 end
        scrollBy(n)
    end
end

-- --- Каждый кадр --------------------------------------------------------------

function C.update(dt)
    if not root then return end
    C.justClosed = false
    acc = acc + dt
    while acc >= 0.05 do
        acc = acc - 0.05
        counter = counter + 1
    end
    if open then keys() end
    if not open and #pending == 0 and not rows[1].shown then return end
    local Wsz = ui.size()
    local W, H = math.floor(Wsz.x / S), math.floor(Wsz.y / S)
    local width = math.max(1, math.min(W - 8, math.floor(C.widthPx() / C.scale)))
    for _, t in ipairs(pending) do push(t, width) end
    if #pending > 0 then pending = {} end
    local opacity = C.opacity * 0.9 + 0.1
    local n = C.lineCount()
    local baseY = H - 43
    for i = 1, 20 do
        local row = rows[i]
        local line = drawn[i + scroll]
        local alpha = 0
        if line and i <= n then
            local age = counter - line.at
            if open then alpha = 1
            elseif age < 200 then
                local d = math.max(0, math.min(1, (1 - age / 200) * 10))
                alpha = d * d
            end
            alpha = alpha * opacity
        end
        local show = alpha * 255 > 3
        if row.shown ~= show then
            row.bg.visible, row.text.visible = show, show
            row.shown = show
        end
        if show then
            local y = baseY - (i - 1) * 9
            if row.y ~= y or row.width ~= width then
                row.bg.place(2 * S, (y - 9) * S, (width + 4) * S, 9 * S)
                row.text.place(4 * S, (y - 9) * S, width * S, 9 * S)
                row.y, row.width = y, width
            end
            if row.line ~= line then row.text.text, row.line = line.text, line end
            if row.alpha ~= alpha then
                row.bg.color = Vec4(0, 0, 0, alpha / 2)
                row.text.text_color = Vec4(1, 1, 1, alpha)
                row.text.shadow_color = Vec4(0.25, 0.25, 0.25, alpha)
                row.alpha = alpha
            end
        end
    end
    if open then
        local inputWidth = math.max(1, W - 4)
        bar.place(2 * S, (H - 15) * S, inputWidth * S, 12 * S)
        field.place(2 * S, (H - 15) * S, inputWidth * S, 12 * S)
    end
end

-- Строки (для проверки): визуальные, сверху новые.
C.drawn = function() return drawn end

-- Самопроверка (--gencheck, строка CHATCHECK): перенос, размеры, затухание.
function C.selfCheck()
    local ok = C.widthPx() == 320 and heightPx(C.heightUnfocused) == 90 and heightPx(1) == 180
        and heightPx(C.heightUnfocused) // 9 == 10
    local wrapOk = true
    for _, line in ipairs(C.wrap(string.rep("word ", 39) .. "word", 320)) do
        if C.textWidth(line) > 320 or line:sub(-1) == " " or line:sub(1, 1) == " " then wrapOk = false end
    end
    local long = C.wrap(string.rep("W", 100), 320)
    local hard = #long >= 2 and C.textWidth(long[1]) <= 320 and table.concat(long) == string.rep("W", 100)
    local function fade(age) local d = math.max(0, math.min(1, (1 - age / 200) * 10)); return d * d end
    local timing = fade(179) == 1 and fade(190) < 1 and fade(190) > 0 and fade(200) == 0
    local ru = "Ёжик съел ещё щей"
    local russian = C.wrap(ru, 37)
    local unicode = utf8.len(table.concat(russian)) ~= nil
        and (table.concat(russian):gsub(" ", "")) == (ru:gsub(" ", "")) and widths[0x401] ~= nil
    for _, line in ipairs(russian) do unicode = unicode and C.textWidth(line) <= 37 end
    local all = ok and wrapOk and hard and timing and unicode
    return string.format("CHATCHECK: %s размеры=%s перенос=%s длинное_слово=%s затухание=%s",
        all and "PASS" or "FAIL", tostring(ok), tostring(wrapOk), tostring(hard), tostring(timing))
end

return C
