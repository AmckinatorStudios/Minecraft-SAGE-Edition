-- The OS clock is consulted at most once per second, including while paused.
local C = {}
local month, day, untilCheck = 0, 0, 0
local networkDate

function C.classify(m,d)
    return m == 12 or m == 1 or m == 2, m == 12 and d >= 24 and d <= 26
end

function C.update(dt)
    if networkDate then month,day=networkDate.month,networkDate.day;return end
    untilCheck = untilCheck - dt
    if untilCheck > 0 then return end
    untilCheck = 1
    local d = time.local_date()
    month, day = d.month, d.day
end

function C.winter() local w=C.classify(month,day); return w end
-- Winter chest skins follow the local season, not saved world time.
function C.chestFestiveFor(m)
    local winter=C.classify(m,1)
    return winter
end
function C.festive() return C.chestFestiveFor(month) end
function C.snapshot() return {month=month,day=day} end
function C.applyNetwork(date) networkDate={month=date.month,day=date.day};month,day=date.month,date.day end
return C
