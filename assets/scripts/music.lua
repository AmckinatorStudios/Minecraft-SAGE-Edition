-- 1.7.10 music contexts; absolute monotonic deadlines, no dependence on FPS.
local pools = {
    menu = {20, 600, {
        "assets/music/menu1.ogg", "assets/music/menu2.ogg",
        "assets/music/menu3.ogg", "assets/music/menu4.ogg",
    }},
    game = {12000, 24000, {
        "assets/music/game/calm1.ogg", "assets/music/game/calm2.ogg", "assets/music/game/calm3.ogg",
        "assets/music/game/hal1.ogg", "assets/music/game/hal2.ogg", "assets/music/game/hal3.ogg",
        "assets/music/game/hal4.ogg", "assets/music/game/nuance1.ogg", "assets/music/game/nuance2.ogg",
        "assets/music/game/piano1.ogg", "assets/music/game/piano2.ogg", "assets/music/game/piano3.ogg",
    }},
}
local Music = {}

function Music.new(clock, play, isPlaying, stop, random, state)
    local self = {}
    local mode, playing, deadline, remaining = nil, false, nil, 5
    random = random or math.random

    function self.update(nextMode, loading)
        local now = clock()
        local pool = pools[nextMode]
        if mode ~= nextMode then
            if playing then
                if isPlaying() then
                    remaining = random(0, pool[1] // 2) / 20
                else
                    remaining = (not state or state() == "ended") and random(pool[1], pool[2]) / 20 or 5
                end
                stop()
            elseif deadline then
                remaining = math.max(0, deadline - now)
            end
            mode, playing, deadline = nextMode, false, nil
        end
        if loading then
            if deadline and not playing then
                remaining, deadline = math.max(0, deadline - now), nil
            end
            return
        end
        if playing then
            if isPlaying() then return end
            local ended = not state or state() == "ended"
            stop()
            -- A failed or externally stopped stream is not a completed song.
            playing, deadline = false, now + (ended and random(pool[1], pool[2]) / 20 or 5)
        end
        deadline = deadline or now + remaining
        if now >= deadline then
            local tracks = pool[3]
            play(tracks[random(1, #tracks)], 1, false, 0, "music")
            playing = true
        end
    end

    function self.snapshot()
        return tostring(deadline and math.max(0, deadline - clock()) or remaining)
    end

    function self.restore(saved)
        local seconds = tonumber(saved)
        if not mode and seconds and seconds >= 0 and seconds <= 1200 then remaining = seconds end
    end
    return self
end

local manager = Music.new(Time.clock, PlayMusic, IsMusicPlaying, StopMusic, nil, audio.music_state)
manager.new = Music.new
function manager.setVolume(v)
    audio.set_bus_volume("music", v)
end
return manager
