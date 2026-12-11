-- Pure vector math for monkey fleeing. Plain {x,y,z} tables, no GMod globals.
local M = {}

-- Point `dist` units from myPos, directly away from threatPos (horizontal
-- direction; z is kept from myPos). If both coincide, flees along +x.
function M.flee_target(myPos, threatPos, dist)
  local dx, dy = myPos.x - threatPos.x, myPos.y - threatPos.y
  local len = math.sqrt(dx * dx + dy * dy)
  if len < 1e-6 then dx, dy, len = 1, 0, 1 end
  return {x = myPos.x + dx / len * dist, y = myPos.y + dy / len * dist, z = myPos.z}
end

-- Vanilla flee node chooser, studied in full (helper/monkeys2, EXE; docs/monkeys_study.md section 6).
-- At a node an alerted monkey runs 0x8003B074 -> 0x80038A1C -> 0x80038120: every neighbour except the node it came
-- from (+0xEC) and the edges the level forbids (0x80038054) is scored by the level's per-route node score (node
-- +0x14 + monkey +0x7B, a designer escape gradient) and taken uphill unless it points within a limit angle of Spike
-- (0x80037DEC: 60 deg under 260 PSX, falling linearly to 0 at 3000; 0 after the "angry" roll 0x80032F24; 0x38 units
-- with +0x248 bit 26; level types 0x29 / 0x43 / 0x35 use 0x80037D6C instead). When no neighbour has a score (all 0,
-- as in GMod, which has no path graph) it returns -1 and the fallback 0x80038A9C(forced) decides:
--   c(n) = dot(normalise(Spike - monkey), normalise(n - monkey)) on the ground plane (0x8003AC54 / 0x800348CC: each
--          vector normalised in 3-D, dot of x and z, Q12);
--   in the neighbour list order: c(n) < cos 60 deg and rand % 100 < 5 -> take n at once;
--   else take the neighbour with the smallest c (the one most directly away from Spike), forced (0x8003B1F0 calls
--   it with a1 = 1, so a neighbour is taken even when none is more than 60 deg off).
M.FLEE_EARLY_COS, M.FLEE_EARLY_CHANCE = 0.5, 0.05
-- The score path's limit angles in degrees (not used in GMod: no node scores), for the record:
-- 0x80037DEC: d < 260 PSX -> 0x2AA units (60 deg); d <= 3000 -> (3000 - d) * 60 / 2740 deg; else 0.
-- 0x80037D6C: d < 800 -> 50 units (4.4 deg: returned raw, an EXE quirk); d <= 2000 -> (2000 - d) / 24 deg; else 0.
function M.limit_angle(dPSX)
  if dPSX < 260 then return 0x2AA * 360 / 4096 end
  if dPSX <= 3000 then return math.floor((3000 - dPSX) * 60 / 2740) end
  return 0
end
function M.avoid_angle(dPSX)
  if dPSX < 800 then return 50 * 360 / 4096 end
  if dPSX <= 2000 then return math.floor((2000 - dPSX) / 24) end
  return 0
end
local function norm3(x, y, z)
  local l = math.sqrt(x * x + y * y + z * z)
  if l < 1e-9 then return 0, 0, 0 end
  return x / l, y / l, z / l
end
-- c(n) for a candidate (positions {x, y, z}, z up)
function M.toward_cos(myPos, threatPos, c)
  local ax, ay = norm3(threatPos.x - myPos.x, threatPos.y - myPos.y, (threatPos.z or 0) - (myPos.z or 0))
  local bx, by = norm3(c.x - myPos.x, c.y - myPos.y, (c.z or 0) - (myPos.z or 0))
  return ax * bx + ay * by
end
-- cands in "neighbour list" order (CHOICE: the order the caller found them); prev (optional) = the point the monkey
-- came from, candidates within prevR of it are skipped (CHOICE: vanilla skips the previous node). Returns the chosen
-- candidate, or nil when there is none (the caller then flees straight away, flee_target: the c = -1 direction).
function M.pick_flee(myPos, threatPos, cands, rng, prev, prevR)
  local best, bestC
  for _, c in ipairs(cands or {}) do
    local skip = prev and prevR and math.sqrt((c.x - prev.x) ^ 2 + (c.y - prev.y) ^ 2) < prevR
    if not skip then
      local k = M.toward_cos(myPos, threatPos, c)
      if k < M.FLEE_EARLY_COS and rng() < M.FLEE_EARLY_CHANCE then return c end
      if not bestC or k < bestC then best, bestC = c, k end
    end
  end
  return best
end

-- [helper/monkeys3] A vanilla node has few neighbours: Fossil Field's path graph (GAME DATA, RAM capture
-- *0x800B4D00, node +0x0B = neighbour count, 198 nodes) has 2 x69, 3 x59, 4 x56, 5 x10, 6 x3, 7 x1 (mean 3.1). The
-- chooser (pick_flee, fallback 0x80038A9C) picks among those few, so a monkey runs "the most away of ~3 ways", not
-- straight away. GMod's navmesh ring around the monkey has dozens of areas: the port draws a node's worth of them
-- (CHOICE: count from the distribution above, picked at random from the ring) before the chooser runs. The calm walk
-- uses the same chooser (EXE: the walk handler 0x8003D9D4 calls 0x8003B074(1, 0) at every node; with no node scores it
-- falls back to 0x80038A9C forced, which measures the neighbours against Spike's position, 0x8003AC54).
M.NODE_DEGREE = {{2, 69}, {3, 59}, {4, 56}, {5, 10}, {6, 3}, {7, 1}}
function M.node_degree(r)
  local total = 0
  for _, d in ipairs(M.NODE_DEGREE) do total = total + d[2] end
  local x = (r or 0) * total
  for _, d in ipairs(M.NODE_DEGREE) do
    if x < d[2] then return d[1] end
    x = x - d[2]
  end
  return M.NODE_DEGREE[#M.NODE_DEGREE][1]
end
-- k distinct candidates drawn at random from cands (all of them when there are no more than k), in draw order.
function M.sample_neighbours(cands, k, rng)
  local pool = {}
  for i, c in ipairs(cands or {}) do pool[i] = c end
  local out = {}
  while #out < k and #pool > 0 do
    local i = math.min(#pool, math.floor(rng() * #pool) + 1)
    out[#out + 1] = table.remove(pool, i)
  end
  return out
end

-- Calm walk target without a path graph: a random heading, len ahead (CHOICE: vanilla walks to a neighbour node).
function M.wander_target(myPos, len, rng)
  local a = rng() * 2 * math.pi
  return {x = myPos.x + math.cos(a) * len, y = myPos.y + math.sin(a) * len, z = myPos.z}
end

-- Clamp a real frame delta to [0, max] (guards first step and long stalls).
function M.clamp_dt(dt, max)
  if not dt or dt < 0 then return 0 end
  if dt > max then return max end
  return dt
end

return M
