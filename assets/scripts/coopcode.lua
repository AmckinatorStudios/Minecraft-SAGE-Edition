-- Session invitation, independent of persistent player identity. Not encryption.
local C={PREFIX="SC2:",LENGTH=16,PUBLIC=6}
local alphabet="ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
function C.normalize(value)
    if type(value)~="string" or #value>128 then return end
    local code=value:upper():gsub("[%s%-]","")
    if #code~=C.LENGTH then return end
    for i=1,#code do if not alphabet:find(code:sub(i,i),1,true) then return end end
    return code
end
function C.create()
    local chars={}
    for i=1,C.LENGTH do local n=math.random(1,#alphabet);chars[i]=alphabet:sub(n,n) end
    return table.concat(chars)
end
function C.public(code) return C.PREFIX..code:sub(1,C.PUBLIC) end
function C.display(code) return code:sub(1,6).."-"..code:sub(7,11).."-"..code:sub(12) end
return C
