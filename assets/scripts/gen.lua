-- Versioned generation entry point. Existing worlds keep their original rules.
local W=require "world"
local G={LEGACY=2,CLASSIC=3,LATEST=4,version=2}
local active
function G.init(seed,version,forced)
    assert(math.type(seed)=="integer","world seed must be a signed 64-bit integer")
    version=version or G.LATEST
    assert(version==G.LEGACY or version==G.CLASSIC or version==G.LATEST,"unknown world generator")
    W.configure(version)
    G.seed,G.version,G.forced=seed,version,forced
    if version==G.LEGACY then
        active=require "genlegacy"
        active.init(seed)
    else
        active=require("genmodern").new(seed,forced,version)
    end
end
function G.biomeAt(x,z)
    return active and active.biomeAt(x,z) or "plains"
end
function G.column(x,z)
    if not active then return W.SEA,"plains" end
    return active.column(x,z)
end
function G.spawnPoint() return active.spawnPoint() end
function G.pickSpawn(x,z)
    if not active.pickSpawn then return x,W.surface(math.floor(x),math.floor(z))+1,z end
    return active.pickSpawn(x,z)
end
function G.generate(c) return active.generate(c) end
function G.selfCheck() return active.selfCheck() end
return G
