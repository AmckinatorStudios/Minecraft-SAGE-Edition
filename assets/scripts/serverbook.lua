-- Local bookmarks only. This module has no networking dependency.
local M = {SLOT="multiplayer_servers", MAX=1024}
local function trim(s) return type(s)=="string" and s:match("^%s*(.-)%s*$") or "" end
function M.name(s)
    s=trim(s)
    local n=utf8.len(s)
    return n and n>0 and n<=64 and not s:find("%c") and s or nil
end
local function ipv4(host)
    if not host:match("^%d+%.%d+%.%d+%.%d+$") then return false end
    for part in host:gmatch("%d+") do
        if #part>3 or tonumber(part)>255 then return false end
    end
    return true
end

local function ipv6(host)
    local compressed=host:find("::",1,true)
    if host:find(":::",1,true) or (compressed and host:find("::",compressed+2,true)) then return false end
    if (host:sub(1,1)==":" and host:sub(1,2)~="::") or
       (host:sub(-1)==":" and host:sub(-2)~="::") then return false end
    local groups=0
    for group in host:gmatch("[^:]+") do
        if #group<=4 and group:match("^%x+$") then
            groups=groups+1
        elseif host:sub(-#group)==group and ipv4(group) then
            groups=groups+2
        else
            return false
        end
    end
    return compressed and groups<8 or not compressed and groups==8
end

function M.address(s)
    s=trim(s)
    if #s>255 or s=="" or s:find("[%s%c]") then return nil end
    local host,p=s:match("^%[([%x:%.]+)%]:?(%d*)$")
    if host then
        if not ipv6(host) or (p~="" and not s:find("]:",1,true)) or s:sub(-1)==":" then return nil end
    else
        host,p=s:match("^([%w%.%-]+):(%d+)$")
        if not host then host=s:match("^([%w%.%-]+)$") end
        if not host or host:find("..",1,true) or not host:match("^[%w]") or not host:match("[%w%.]$") then return nil end
        if host:match("^%d+%.%d+%.%d+%.%d+$") and not ipv4(host) then return nil end
        for label in host:gmatch("[^%.]+") do
            if #label>63 or label:sub(1,1)=="-" or label:sub(-1)=="-" then return nil end
        end
    end
    if p and p~="" and (#p>5 or tonumber(p)<1 or tonumber(p)>65535) then return nil end
    return s
end
function M.load()
    if not HasSave(M.SLOT) then return {} end
    local ok,data=pcall(LoadGame,M.SLOT)
    if not ok or type(data)~="table" or type(data.entries)~="table" then return nil,"Could not read the saved server list" end
    local out={}
    for i=1,math.min(#data.entries,M.MAX) do
        local row=data.entries[i]
        if type(row)~="table" then return nil,"Invalid entry in the saved server list" end
        local n,a=M.name(row.name),M.address(row.address)
        if not n or not a then return nil,"Invalid entry in the saved server list" end
        out[i]={name=n,address=a}
    end
    if #data.entries>M.MAX then return nil,"Saved server list is too large" end
    return out
end
function M.write(rows,index,row)
    local nextRows={}
    for i,r in ipairs(rows) do nextRows[i]=r end
    if index~=nil and (index%1~=0 or not nextRows[index]) then return nil,"Select a server first" end
    if row then
        local n,a=M.name(row.name),M.address(row.address)
        if not n or not a then return nil,"Enter a valid name and address" end
        if not index and #nextRows>=M.MAX then return nil,"The server list is full" end
        nextRows[index or (#nextRows+1)]={name=n,address=a}
    elseif index then
        table.remove(nextRows,index)
    else
        return nil,"Select a server first"
    end
    local ok,saved=pcall(SaveGame,M.SLOT,{entries=nextRows},{version=1,compress=false})
    if not ok or not saved then return nil,"Could not save the server list" end
    return nextRows
end
return M
