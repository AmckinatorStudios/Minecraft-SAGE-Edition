-- Expanded outside boundary of a union of axis-aligned boxes.
-- Sampling between its face coordinates makes paired coplanar faces disappear,
-- and joining along each axis avoids seams at half-block boundaries.
local O = {}
local cache = {}
local GROW = 0.002

function O.edges(key, boxes)
    if cache[key] then return cache[key] end
    local coords, expanded, occupied = {{}, {}, {}}, {}, {}
    for _, box in ipairs(boxes) do
        local b = {}
        for a = 1, 3 do
            b[a], b[a + 3] = box[a] - GROW, box[a + 3] + GROW
            coords[a][b[a]], coords[a][b[a + 3]] = true, true
        end
        expanded[#expanded + 1] = b
    end
    for a = 1, 3 do
        local p = {}
        for v in pairs(coords[a]) do p[#p + 1] = v end
        table.sort(p)
        coords[a] = p
    end
    local X, Y, Z = coords[1], coords[2], coords[3]
    for i = 1, #X - 1 do for j = 1, #Y - 1 do for k = 1, #Z - 1 do
        local x, y, z = (X[i] + X[i + 1]) / 2, (Y[j] + Y[j + 1]) / 2, (Z[k] + Z[k + 1]) / 2
        for _, b in ipairs(expanded) do
            if x > b[1] and y > b[2] and z > b[3] and x < b[4] and y < b[5] and z < b[6] then
                occupied[i .. ":" .. j .. ":" .. k] = true
                break
            end
        end
    end end end
    local edges = {}
    for axis = 1, 3 do
        local u, v = axis % 3 + 1, (axis + 1) % 3 + 1
        local p, start = {}, nil
        for j = 1, #coords[u] do for k = 1, #coords[v] do
            for i = 1, #coords[axis] do
                local q = 0
                p[axis] = i
                if i < #coords[axis] then
                    for du = 0, 1 do for dv = 0, 1 do
                        p[u], p[v] = j - du, k - dv
                        if occupied[p[1] .. ":" .. p[2] .. ":" .. p[3]] then
                            q = q | (1 << (du + 2 * dv))
                        end
                    end end
                end
                local boundary = q ~= 0 and q ~= 15 and q ~= 3 and q ~= 5 and q ~= 10 and q ~= 12
                if boundary and not start then start = i end
                if not boundary and start then
                    local edge = {}
                    p[axis], p[u], p[v] = start, j, k
                    for a = 1, 3 do edge[a], edge[a + 3] = coords[a][p[a]], coords[a][p[a]] end
                    edge[axis + 3] = coords[axis][i]
                    edges[#edges + 1] = edge
                    start = nil
                end
            end
        end end
    end
    cache[key] = edges
    return edges
end

return O