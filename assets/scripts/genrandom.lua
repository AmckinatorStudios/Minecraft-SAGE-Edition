-- Java's 48-bit LCG, using Lua 5.4's defined wrapping 64-bit integers.
local R={}
local Methods={}
Methods.__index=Methods
local MULT, MASK=0x5DEECE66D,(1<<48)-1
function R.new(seed)
    return setmetatable({},Methods):setSeed(seed)
end
function Methods:setSeed(seed)
    self.state=((assert(math.tointeger(seed),"seed must be a signed 64-bit integer")) ~ MULT)&MASK
    return self
end
function Methods:next(bits)
    self.state=(self.state*MULT+11)&MASK
    return self.state>>(48-bits)
end
local function signed32(a)
    return a<0x80000000 and a or a-0x100000000
end
function Methods:nextInt(bound)
    if bound==nil then return signed32(self:next(32)) end
    assert(math.type(bound)=="integer" and bound>0 and bound<=0x7fffffff,"invalid Java Random bound")
    if bound&(bound-1)==0 then return (bound*self:next(31))>>31 end
    while true do
        local a=self:next(31)
        local b=a%bound
        if a-b+bound-1<0x80000000 then return b end
    end
end
function Methods:nextLong()
    return (signed32(self:next(32))<<32)+signed32(self:next(32))
end
function Methods:nextFloat() return self:next(24)/16777216 end
function Methods:nextDouble() return (self:next(26)*134217728+self:next(27))/9007199254740992 end
function Methods:nextBoolean() return self:next(1)~=0 end
return R
