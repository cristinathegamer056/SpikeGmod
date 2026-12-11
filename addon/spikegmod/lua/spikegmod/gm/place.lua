-- Shared placement maths of the Spike gamemodes (Monkey Hunt, Spike Race [helper/race]). Pure Lua: points are plain
-- {x, y, z} tables (GMod Vectors work too). The server glue (spikegmod/gm/spots_sv.lua) makes candidate points on the
-- ground with navmesh areas or traces and asks this module. Moved here from gamemodes/monkeyhunt/.../mh_place.lua
-- (which still carries Monkey Hunt's own picking). All distances in GMod units; every value is a CHOICE / GUESS.
local M = {}

M.NAV_MIN_SIDE = 24     -- CHOICE: nav areas narrower than this are skipped (the monkey hull is 20 wide)
-- Fallback (no navmesh): random walks out from the spawn points.
M.RING_MIN, M.RING_MAX = 150, 2500        -- GUESS: one hop's length
M.HOPS = 3                                -- CHOICE: hops from a spawn point (reaches through doorways of a room)
M.MIN_NORMAL_Z = 0.7                      -- CHOICE: steeper ground (> ~45 deg) is not a place to stand
M.BACKOFF = 24                            -- CHOICE: stop this far before a wall a hop ran into

local function d2(a, b)
  local dx, dy, dz = a.x - b.x, a.y - b.y, (a.z - b.z) * 2   -- height counts double: a floor above is "far"
  return dx * dx + dy * dy + dz * dz
end
M.d2 = d2

-- Area of the x/y bounding box of points (fallback estimate of the walkable ground).
function M.bbox_area(points)
  if #points == 0 then return 0 end
  local x0, x1, y0, y1 = math.huge, -math.huge, math.huge, -math.huge
  for _, p in ipairs(points) do
    x0, x1 = math.min(x0, p.x), math.max(x1, p.x)
    y0, y1 = math.min(y0, p.y), math.max(y1, p.y)
  end
  return (x1 - x0) * (y1 - y0)
end

-- Index into a list of weights by r in [0, total). Bigger nav areas get more samples.
function M.weighted_index(weights, total, r)
  local acc = 0
  for i, w in ipairs(weights) do
    acc = acc + w
    if r < acc then return i end
  end
  return #weights
end

-- Nav area filter. a = {sx, sy, underwater, blocked}.
function M.nav_area_ok(a)
  if a.underwater or a.blocked then return false end
  return (a.sx or 0) >= M.NAV_MIN_SIDE and (a.sy or 0) >= M.NAV_MIN_SIDE
end

-- Ground probe filter (fallback and nav points). g = {hit, sky, startsolid, water, normal_z, hull_clear, liquid}.
function M.ground_ok(g)
  if not g.hit or g.sky or g.startsolid or g.water or g.liquid then return false end
  if (g.normal_z or 0) < M.MIN_NORMAL_Z then return false end
  return g.hull_clear ~= false
end

-- One hop of the fallback walk: a random direction and length from origin. rand() -> [0, 1).
-- Returns the target point and the unit direction.
function M.hop_target(origin, rand)
  local a = rand() * 2 * math.pi
  local r = M.RING_MIN + rand() * (M.RING_MAX - M.RING_MIN)
  local dx, dy = math.cos(a), math.sin(a)
  return {x = origin.x + dx * r, y = origin.y + dy * r, z = origin.z}, {x = dx, y = dy}
end

-- Where a hop stops: at the target, or BACKOFF before the wall it ran into (frac = trace fraction 0..1).
function M.hop_stop(origin, target, dir, frac)
  local len = math.sqrt((target.x - origin.x) ^ 2 + (target.y - origin.y) ^ 2) * (frac or 1)
  if (frac or 1) < 1 then len = len - M.BACKOFF end
  if len < M.BACKOFF then return nil end   -- a wall right in front: no point
  return {x = origin.x + dir.x * len, y = origin.y + dir.y * len, z = origin.z}
end

return M
