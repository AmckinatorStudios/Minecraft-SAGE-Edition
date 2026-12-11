-- Voxel sections stay mutable numeric arrays on the game thread.
-- Transport generated blocks in a local palette + one byte per voxel.
-- Rare sections over 255 unique states keep the raw lossless representation.
local P={}
function P.encode(sec)
    local lut,palette,bytes,payload={},{},{},{}
    for i=1,4096 do
        local state=sec[i]
        local j=lut[state]
        if not j then
            j=#palette+1
            if j>255 then return sec end
            lut[state],palette[j]=j,state
        end
        local k=(i-1)%128+1
        bytes[k]=j
        if k==128 then payload[#payload+1]=string.char(table.unpack(bytes)) end
    end
    return {palette=palette,cells=table.concat(payload)}
end
function P.decode(encoded)
    if not encoded.palette then return encoded end
    local sec={}
    local data,lookup=encoded.cells,encoded.palette
    assert(#data==4096,"invalid generated section size")
    for i=1,4096 do sec[i]=lookup[data:byte(i)] end
    return sec
end
return P
