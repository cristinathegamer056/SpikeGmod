-- Spike Race (NOT VANILLA: the random course, docs/RACE.md "Course"): course building on any map, pure Lua.
-- The server (gamemode/init.lua) turns the map into a GRAPH of reachable ground points:
--   * with a navmesh: one node per nav area (its centre), edges = the area's connections (directed);
--   * without: the traced hops out of the spawn points (spikegmod/gm/spots_sv.lua traceCandidates), each hop an edge
--     (a hop is a straight hull trace, so it is walkable; back the other way only when it does not climb too much).
-- This module picks a start, then N checkpoints and the finish as a chain: each next gate is about one leg's PATH
-- distance further on (Dijkstra over the graph = reachable), away from the earlier gates, on a node the server checked
-- (ground, no water, not in a wall). It also spreads the speed rings along the legs' paths and lays out the start line.
-- Points are plain {x, y, z} tables (GMod Vectors work too). Every value here is a CHOICE / GUESS.
local M = {}

M.CLIMB_MAX = 64          -- GUESS: the most a hop may climb and still be walked back (Spike's double jump is higher)
M.SEP = {0.45, 0.25, 0}   -- CHOICE: a new gate keeps this share of a leg away (straight) from every earlier gate
M.WINDOW = {{0.75, 1.35}, {0.5, 1.8}, {0.25, 3}, {0.05, math.huge}}   -- CHOICE: accepted path length / wanted leg
M.STARTS = 4              -- CHOICE: start nodes tried (fewer when one fits well); the best course wins
M.RING_GATE_GAP = 200     -- CHOICE: no ring closer than this to a gate (or the start) along the path
M.SLOT_GAP = 56           -- CHOICE: start-line spacing (the player hull is 32 wide)
M.SLOTS_PER_ROW = 6       -- CHOICE
M.ROW_GAP = 72            -- CHOICE

local function dist(a, b)
  local dx, dy, dz = a.x - b.x, a.y - b.y, a.z - b.z
  return math.sqrt(dx * dx + dy * dy + dz * dz)
end
local function dist2d(a, b) local dx, dy = a.x - b.x, a.y - b.y return math.sqrt(dx * dx + dy * dy) end
M.dist = dist

-- ------------------------------------------------------------------------------------------------ graph
-- g = {nodes = {{x,y,z}...}, out = {[i] = {{j, w}, ...}}}
function M.new_graph() return {nodes = {}, out = {}} end
function M.add_node(g, p) g.nodes[#g.nodes + 1] = p g.out[#g.nodes] = {} return #g.nodes end
function M.add_edge(g, i, j, w)
  if i == j then return end
  local o = g.out[i]
  for _, e in ipairs(o) do if e[1] == j then return end end
  o[#o + 1] = {j, w or dist(g.nodes[i], g.nodes[j])}
end

-- The graph of a map without a navmesh: origins (spawn points) + hop points; links[i] = the point hop i started from
-- (> 0: an index into points, < 0: -k = origin k). Forward along each hop always; back only if it climbs <= CLIMB_MAX.
-- Returns the graph and pointNode[i] (node of points[i]); origins are nodes too (originNode[k]).
function M.graph_from_hops(points, links, origins)
  local g = M.new_graph()
  local originNode, pointNode = {}, {}
  for k, o in ipairs(origins or {}) do originNode[k] = M.add_node(g, o) end
  for i, p in ipairs(points) do pointNode[i] = M.add_node(g, p) end
  for i, l in ipairs(points) do
    local from = links[i]
    local a = from and ((from > 0) and pointNode[from] or originNode[-from])
    if a then
      local b = pointNode[i]
      M.add_edge(g, a, b)
      if g.nodes[a].z - g.nodes[b].z <= M.CLIMB_MAX then M.add_edge(g, b, a) end   -- b -> a climbs a.z - b.z
    end
  end
  return g, pointNode, originNode
end

-- Reversed edges (for "distance TO a gate" fields).
function M.reverse(g)
  local r = {nodes = g.nodes, out = {}}
  for i = 1, #g.nodes do r.out[i] = {} end
  for i, o in ipairs(g.out) do for _, e in ipairs(o) do local t = r.out[e[1]] t[#t + 1] = {i, e[2]} end end
  return r
end

-- Binary heap of {node, d}.
local function push(h, n, d)
  h[#h + 1] = {n, d}
  local i = #h
  while i > 1 do
    local p = math.floor(i / 2)
    if h[p][2] <= h[i][2] then break end
    h[p], h[i] = h[i], h[p]
    i = p
  end
end
local function pop(h)
  local top = h[1]
  local last = table.remove(h)
  if #h > 0 then
    h[1] = last
    local i = 1
    while true do
      local l, r, s = 2 * i, 2 * i + 1, i
      if l <= #h and h[l][2] < h[s][2] then s = l end
      if r <= #h and h[r][2] < h[s][2] then s = r end
      if s == i then break end
      h[s], h[i] = h[i], h[s]
      i = s
    end
  end
  return top
end

-- M.work: optional callback the server sets while it builds a course in a coroutine: called every WORK_STEP heap pops so
-- a big navmesh is spread over several ticks (it yields).
M.WORK_STEP = 1500
M.work = nil

-- Shortest path lengths from src (a node or a list of nodes). Returns dist[node] (nil = unreachable), prev[node].
function M.dijkstra(g, src)
  local d, prev, h = {}, {}, {}
  local work, pops = M.work, 0
  local srcs = type(src) == "table" and src or {src}
  for _, s in ipairs(srcs) do d[s] = 0 push(h, s, 0) end
  while #h > 0 do
    local t = pop(h)
    local n, dn = t[1], t[2]
    if work then pops = pops + 1 if pops % M.WORK_STEP == 0 then work() end end
    if dn <= d[n] then
      for _, e in ipairs(g.out[n] or {}) do
        local nd = dn + e[2]
        if d[e[1]] == nil or nd < d[e[1]] then d[e[1]] = nd prev[e[1]] = n push(h, e[1], nd) end
      end
    end
  end
  return d, prev
end

function M.path_to(prev, src, dst)
  local p, n = {}, dst
  while n do
    table.insert(p, 1, n)
    if n == src then return p end
    n = prev[n]
  end
  return nil
end

-- ------------------------------------------------------------------------------------------------ course
-- g: the graph; ok[node] = true for nodes the server checked as gate spots (ground, dry, room); n = checkpoints
-- (gates before the finish); length = wanted total path length; rand(k) -> 1..k; opts.start = a forced start node.
-- Returns course = {nodes = {start, g1 .. gn, finish}, legs = {{node path}, ...}, leg_len = {...}, length = total,
-- wanted = length, gates = count after the start, short = true when fewer gates or a much shorter course came out}
-- or nil when not even one leg fits.
local function try_from(g, ok, start, n, length, rand)
  local want = length / (n + 1)
  local nodes, legs, lens = {start}, {}, {}
  local total = 0
  local cur = start
  for k = 1, n + 1 do
    local d, prev = M.dijkstra(g, cur)
    local pick
    for _, win in ipairs(M.WINDOW) do
      for _, sep in ipairs(M.SEP) do
        local cands = {}
        for j, dj in pairs(d) do
          if ok[j] and j ~= cur and dj >= want * win[1] and dj <= want * win[2] then
            local far = true
            for _, q in ipairs(nodes) do
              if dist(g.nodes[j], g.nodes[q]) < want * sep then far = false break end
            end
            if far then cands[#cands + 1] = j end
          end
        end
        if #cands > 0 then
          table.sort(cands)   -- pairs() order is not stable: sort so a seeded rand gives one course
          -- prefer path lengths near the wanted leg: random among the best quarter
          table.sort(cands, function(a, b)
            local ea, eb = math.abs(d[a] - want), math.abs(d[b] - want)
            if ea ~= eb then return ea < eb end
            return a < b
          end)
          local top = math.max(1, math.ceil(#cands / 4))
          pick = cands[rand(top)]
          break
        end
      end
      if pick then break end
    end
    if not pick then break end
    legs[#legs + 1] = M.path_to(prev, cur, pick)
    lens[#lens + 1] = d[pick]
    total = total + d[pick]
    nodes[#nodes + 1] = pick
    cur = pick
  end
  return {nodes = nodes, legs = legs, leg_len = lens, length = total, wanted = length, gates = #nodes - 1}
end

local function score(c, n)
  -- more gates first, then the total closest to the wanted length
  return (c.gates >= n + 1 and 0 or (n + 1 - c.gates) * 1e9) + math.abs(c.length - c.wanted)
end

function M.build(g, ok, n, length, rand, opts)
  opts = opts or {}
  local starts = {}
  if opts.start then starts = {opts.start}
  else
    local pool = {}
    for i = 1, #g.nodes do if ok[i] then pool[#pool + 1] = i end end
    for _ = 1, math.min(M.STARTS, #pool) do
      local k = rand(#pool)
      starts[#starts + 1] = pool[k]
      table.remove(pool, k)
    end
  end
  local best
  for _, s in ipairs(starts) do
    local c = try_from(g, ok, s, n, length, rand)
    if c.gates >= 1 and (not best or score(c, n) < score(best, n)) then best = c end
    if best and best.gates >= n + 1 and math.abs(best.length - length) <= 0.25 * length then break end
  end
  if not best then return nil end
  best.short = best.gates < n + 1 or best.length < 0.6 * length
  return best
end

-- The gate points (1 .. gates) and the start point of a course.
function M.points(g, course)
  local out = {}
  for i, n in ipairs(course.nodes) do out[i] = g.nodes[n] end
  return out   -- out[1] = start, out[k + 1] = gate k
end

-- Message for everyone when the course came out smaller than asked, or nil.
function M.short_message(course, n, length, nav)
  if not course.short then return nil end
  local tip = nav and "" or " Generate a navmesh (race menu) for longer courses."
  return string.format("This map only fits a %d-gate, %d u course (asked: %d checkpoints + finish, %d u).%s",
    course.gates, math.floor(course.length + 0.5), n, length, tip)
end

-- ------------------------------------------------------------------------------------------------ rings
-- Polyline of a leg (list of points).
function M.leg_points(g, path) local out = {} for i, n in ipairs(path) do out[i] = g.nodes[n] end return out end

-- Point and direction at arc length s along a polyline.
function M.along(pts, s)
  local acc = 0
  for i = 1, #pts - 1 do
    local a, b = pts[i], pts[i + 1]
    local l = dist(a, b)
    if l > 0 and acc + l >= s then
      local f = (s - acc) / l
      local dx, dy, dz = b.x - a.x, b.y - a.y, b.z - a.z
      local h = math.sqrt(dx * dx + dy * dy)
      return {x = a.x + dx * f, y = a.y + dy * f, z = a.z + dz * f},
             h > 0 and {x = dx / h, y = dy / h, z = 0} or {x = 1, y = 0, z = 0}
    end
    acc = acc + l
  end
  local a, b = pts[#pts - 1] or pts[1], pts[#pts]
  local dx, dy = b.x - a.x, b.y - a.y
  local h = math.sqrt(dx * dx + dy * dy)
  return {x = b.x, y = b.y, z = b.z}, h > 0 and {x = dx / h, y = dy / h, z = 0} or {x = 1, y = 0, z = 0}
end

function M.poly_len(pts)
  local l = 0
  for i = 1, #pts - 1 do l = l + dist(pts[i], pts[i + 1]) end
  return l
end

-- count rings spread over the legs in proportion to their length, evenly along each leg, never within RING_GATE_GAP
-- of either end of a leg (the gates). Returns {{pos, dir, leg, s}, ...} (the server snaps each to the ground and drops
-- the ones that do not fit).
function M.rings(g, course, count)
  local out = {}
  if count <= 0 then return out end
  local polys, usable, total = {}, {}, 0
  for i, path in ipairs(course.legs) do
    polys[i] = M.leg_points(g, path)
    usable[i] = math.max(0, M.poly_len(polys[i]) - 2 * M.RING_GATE_GAP)
    total = total + usable[i]
  end
  if total <= 0 then return out end
  -- largest remainder share per leg
  local share, left, rem = {}, count, {}
  for i = 1, #polys do
    local exact = count * usable[i] / total
    share[i] = math.floor(exact)
    left = left - share[i]
    rem[#rem + 1] = {i, exact - share[i]}
  end
  table.sort(rem, function(a, b) if a[2] ~= b[2] then return a[2] > b[2] end return a[1] < b[1] end)
  for k = 1, left do share[rem[k][1]] = share[rem[k][1]] + 1 end
  for i, pts in ipairs(polys) do
    local k = share[i]
    for j = 1, k do
      local s = M.RING_GATE_GAP + usable[i] * (j - 0.5) / k
      local p, d = M.along(pts, s)
      out[#out + 1] = {pos = p, dir = d, leg = i, s = s}
    end
  end
  return out
end

-- ------------------------------------------------------------------------------------------------ start line
-- Slots for n players behind the start point, facing dir (unit x/y): rows of SLOTS_PER_ROW across the direction,
-- each row ROW_GAP further back. Returns more than n slots (2 n + 6) so the server can skip the ones in walls.
function M.start_slots(start, dir, n)
  local fx, fy = dir.x, dir.y
  local h = math.sqrt(fx * fx + fy * fy)
  if h == 0 then fx, fy = 1, 0 else fx, fy = fx / h, fy / h end
  local rx, ry = -fy, fx
  local out = {}
  local want = 2 * n + 6
  local row = 0
  while #out < want do
    for c = 0, M.SLOTS_PER_ROW - 1 do
      -- centre-out across the row: 0, +1, -1, +2, -2, ...
      local k = (c % 2 == 1) and ((c + 1) / 2) or -(c / 2)
      local back = row * M.ROW_GAP
      out[#out + 1] = {x = start.x + rx * k * M.SLOT_GAP - fx * back, y = start.y + ry * k * M.SLOT_GAP - fy * back,
                       z = start.z}
      if #out >= want then break end
    end
    row = row + 1
  end
  return out
end

-- ------------------------------------------------------------------------------------------------ gates
-- Did the move from p0 to p1 pass through a gate cylinder (centre c on the ground, radius r, height h)? The segment's
-- closest approach in x/y, with the height at that point inside [c.z - 16, c.z + h].
function M.crossed(p0, p1, c, r, h)
  local dx, dy = p1.x - p0.x, p1.y - p0.y
  local l2 = dx * dx + dy * dy
  local t = 0
  if l2 > 0 then t = math.max(0, math.min(1, ((c.x - p0.x) * dx + (c.y - p0.y) * dy) / l2)) end
  local x, y, z = p0.x + dx * t, p0.y + dy * t, p0.z + (p1.z - p0.z) * t
  local ex, ey = x - c.x, y - c.y
  if ex * ex + ey * ey > r * r then return false end
  return z >= c.z - 16 and z <= c.z + h
end

-- A ring (a vertical disc at centre c, facing dir, radius r): did the move p0 -> p1 pass through it? The segment
-- crosses the ring's plane within r of the centre (or ends within the ring's thickness of it).
function M.through_ring(p0, p1, c, dir, r, thick)
  thick = thick or 24
  local function side(p) return (p.x - c.x) * dir.x + (p.y - c.y) * dir.y + (p.z - c.z) * (dir.z or 0) end
  local s0, s1 = side(p0), side(p1)
  local q
  if (s0 <= 0 and s1 >= 0) or (s0 >= 0 and s1 <= 0) then
    local t = (s0 == s1) and 0 or s0 / (s0 - s1)
    q = {x = p0.x + (p1.x - p0.x) * t, y = p0.y + (p1.y - p0.y) * t, z = p0.z + (p1.z - p0.z) * t}
  elseif math.abs(s1) <= thick then
    q = p1
  else
    return false
  end
  return dist(q, c) <= r
end

-- Distance from p to the next gate: through the graph when a field is given (field[node] = path distance from node
-- to the gate, near = the node closest to p), else straight.
function M.to_gate(p, gate, field, near, g)
  if field and near and field[near] then return field[near] + dist(p, g.nodes[near]) end
  return dist(p, gate)
end

-- Arrow on the HUD: the yaw (degrees, GMod convention: 0 = +x, 90 = +y) from p to q.
function M.yaw_to(p, q) return math.deg(math.atan2(q.y - p.y, q.x - p.x)) end

-- ------------------------------------------------------------------------------------------------ vanilla course
-- An Ape Escape map that carries its vanilla race (level data `course`, builder/levels/export.py level_extras;
-- Stadium Attack, user 2026-12-12: the vanilla course instead of random checkpoints): Spike's start (facing yaw),
-- no checkpoints, the goal box = the finish, the dash zones = the speed rings (their vanilla boxes). docs/RACE.md.
-- Length / distance to the finish: straight (CHOICE: the vanilla course has no path data).
function M.vanilla(vc)
  local yaw = math.rad(vc.yaw or 0)
  local start = {x = vc.start.x, y = vc.start.y, z = vc.start.z}
  local g = vc.goal
  local goal = {x = g.x, y = g.y, z = g.z}
  local rings = {}
  for i, d in ipairs(vc.dash or {}) do
    local c = {x = (d.mins.x + d.maxs.x) / 2, y = (d.mins.y + d.maxs.y) / 2, z = (d.mins.z + d.maxs.z) / 2}
    rings[i] = {pos = c, dir = d.axis == "y" and {x = 0, y = 1} or {x = 1, y = 0}, box = d}
  end
  return {course = {gates = 1, length = dist2d(start, goal), nodes = {}, legs = {}}, points = {start, goal},
          rings = rings, start_dir = {x = math.cos(yaw), y = math.sin(yaw)}, nav = false, vanilla = true,
          goal = {x = g.x, y = g.y, hx = g.hx, hy = g.hy}}
end

-- Vanilla region test (EXE 0x8009091C): |dx| <= half x, |dz| <= half z, floor <= feet <= top (inclusive).
function M.in_box(b, p)
  return p.x >= b.mins.x and p.x <= b.maxs.x and p.y >= b.mins.y and p.y <= b.maxs.y and p.z >= b.mins.z
    and p.z <= b.maxs.z
end

-- The goal box (race overlay 0x8013D010 / 0x8013D060: |dx| < half x and |dz| < half z, strict, no height test).
function M.in_goal(g, p) return math.abs(p.x - g.x) < g.hx and math.abs(p.y - g.y) < g.hy end

-- The move p0 -> p1 (one race tick, 0.1 s = up to 48 u at the dash's 480 u/s) touched the test? Sampled every
-- STEP u (CHOICE: vanilla tests every 1/30 s, at most 16 u apart).
M.SAMPLE_STEP = 16
function M.segment_hits(test, p0, p1)
  local n = math.max(1, math.ceil(dist(p0, p1) / M.SAMPLE_STEP))
  for k = 0, n do
    local t = k / n
    if test({x = p0.x + (p1.x - p0.x) * t, y = p0.y + (p1.y - p0.y) * t, z = p0.z + (p1.z - p0.z) * t}) then
      return true
    end
  end
  return false
end

M.dist2d = dist2d
return M
