-- Gameplay systems keep cold save data by chunk, not in their frame loops.
local W=require "world"
local R={}
local indexes={}
local methods={}
local function cell(x,z) return W.ckey(math.floor(x)//16,math.floor(z)//16) end

local function activate(i,k,value,on)
    local old=i.active[k]
    if on then
        if old and old~=value and i.sleep then i.sleep(old) end
        i.active[k]=value
    elseif old then
        i.active[k]=nil
        if i.sleep then i.sleep(old) end
    end
end

function R.new(eligible,sleep)
    local i=setmetatable({active={},buckets={},where={},eligible=eligible,sleep=sleep},{__index=methods})
    indexes[#indexes+1]=i
    return i
end

function methods:erase(k)
    local ck=self.where[k]
    if not ck then return end
    activate(self,k,nil,false)
    local b=self.buckets[ck]
    b[k],self.where[k]=nil,nil
    if not next(b) then self.buckets[ck]=nil end
end

function methods:set(k,x,z,value)
    local ck=cell(x,z)
    local old=self.where[k]
    if ck==old then
        local b=self.buckets[ck]
        if b[k]~=value then
            b[k]=value
            activate(self,k,value,self.eligible(W.chunks[ck]))
        end
        return
    end
    if old then
        local b=self.buckets[old]
        b[k]=nil
        if not next(b) then self.buckets[old]=nil end
    end
    local b=self.buckets[ck]
    if not b then b={};self.buckets[ck]=b end
    b[k],self.where[k]=value,ck
    activate(self,k,value,self.eligible(W.chunks[ck]))
end

function methods:clear()
    if self.sleep then for _,v in pairs(self.active) do self.sleep(v) end end
    self.active,self.buckets,self.where={},{},{}
end

function R.refresh(cx,cz)
    local ck=W.ckey(cx,cz)
    local c=W.chunks[ck]
    for _,i in ipairs(indexes) do
        local b=i.buckets[ck]
        if b then
            local on=i.eligible(c)
            for k,v in pairs(b) do activate(i,k,v,on) end
        end
    end
end

function R.present(c)
    local net=package.loaded.coopgame
    return c and (c.built and not c.hidden or net and net.keepChunk(c.cx,c.cz))
end
function R.generated(c) return c and c.generated end
return R
