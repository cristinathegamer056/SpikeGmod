-- Monkey Hunt (NOT VANILLA, docs/MONKEYHUNT.md): where the monkeys go. Pure Lua: points are plain {x, y, z} tables
-- (GMod Vectors work too). The server (gamemode/init.lua) makes the candidate points with navmesh areas or traces
-- and asks this module which to use. All distances in GMod units; every value is a CHOICE / GUESS.
-- [helper/race] The generic maths (ground / nav filters, the fallback hops, distances) moved to the shared
-- spikegmod/gm/place.lua (Spike Race uses it too); copied in here so Monkey Hunt reads it as before (P.ground_ok, ...).
local Base
if include then Base = include("spikegmod/gm/place.lua") else Base = require("spikegmod.gm.place") end
local M = {}
for k, v in pairs(Base) do M[k] = v end
M.Base = Base

M.MIN_PLAYER = 750      -- CHOICE: the farthest vanilla notice range (a running Spike, monkey_brain.lua), so no
                        -- monkey sees a player the moment it appears
M.MIN_PLAYER_HARD = 96  -- CHOICE: last resort on a tiny map, never closer than this to a player
M.SPACING_MIN, M.SPACING_MAX = 96, 1500   -- GUESS: bounds of the wanted gap between two monkeys
M.CANDIDATES_PER_MONKEY = 8               -- CHOICE: candidate points made per wanted monkey
local d2 = Base.d2

-- Wanted gap between monkeys for n monkeys on `area` square units of walkable ground: half the side of the square
-- each monkey would get, clamped. Big open maps spread monkeys far apart, tiny ones pack them.
function M.spacing_for(n, area)
  if not n or n <= 0 or not area or area <= 0 then return M.SPACING_MIN end
  local s = 0.5 * math.sqrt(area / n)
  return math.max(M.SPACING_MIN, math.min(M.SPACING_MAX, s))
end

-- Pick up to n points from cands, spread out and away from players.
-- Greedy over a shuffled list, in passes that relax first the spacing (to 0), then the player distance (to half,
-- then MIN_PLAYER_HARD):
-- a tiny map gives what fits; the caller reports "placed k of n". opts = {spacing, min_player, rand(k) -> 1..k}.
-- Returns the chosen points (list) and the pass that filled the last one (1 = nothing relaxed).
function M.pick(cands, players, n, opts)
  opts = opts or {}
  local rand = opts.rand or math.random
  local sp = opts.spacing or M.SPACING_MIN
  local mp = opts.min_player or M.MIN_PLAYER
  local order = {}
  for i = 1, #cands do order[i] = i end
  for i = #order, 2, -1 do                       -- Fisher-Yates
    local j = rand(i)
    order[i], order[j] = order[j], order[i]
  end
  local passes = {{sp, mp}, {sp / 2, mp}, {sp / 4, mp}, {0, mp}, {0, mp / 2}, {0, math.min(mp, M.MIN_PLAYER_HARD)}}
  local chosen, used, lastPass = {}, {}, 1
  for pi, pass in ipairs(passes) do
    if #chosen >= n then break end
    local s2, p2 = pass[1] * pass[1], pass[2] * pass[2]
    for _, i in ipairs(order) do
      if #chosen >= n then break end
      if not used[i] then
        local c = cands[i]
        local ok = true
        for _, p in ipairs(players or {}) do
          if d2(c, p) < p2 then ok = false break end
        end
        if ok and s2 > 0 then
          for _, q in ipairs(chosen) do
            if d2(c, q) < s2 then ok = false break end
          end
        end
        if ok and s2 == 0 then   -- even with no wanted gap two monkeys never share one spot
          for _, q in ipairs(chosen) do
            if d2(c, q) < 24 * 24 then ok = false break end
          end
        end
        if ok then
          chosen[#chosen + 1] = c
          used[i] = true
          lastPass = pi
        end
      end
    end
  end
  return chosen, lastPass
end

-- [helper/dispenser] Cookie dispensers keep this far from every monkey's spot (CHOICE: not on top of a monkey).
M.DISP_FROM_MONKEY = 128
-- The candidates farther than dist from every point of `from` (same distance rule as pick: height counts double).
function M.away_from(cands, from, dist)
  local out, d2min = {}, dist * dist
  for _, c in ipairs(cands) do
    local ok = true
    for _, f in ipairs(from) do if d2(c, f) < d2min then ok = false break end end
    if ok then out[#out + 1] = c end
  end
  return out
end

-- [helper/disp100] Up to 100 dispensers: the placement runs over several ticks (init.lua placeDispensers, a coroutine)
-- with at most TRACES_PER_TICK traces (and DISP_SPAWN_PER_TICK spawns) a tick, so a big count never freezes the server.
M.TRACES_PER_TICK = 300       -- CHOICE: traces (TraceLine / TraceHull / PointContents) a placement tick may make
M.DISP_SPAWN_PER_TICK = 20    -- CHOICE: dispensers spawned a tick
M.DISP_CANDIDATES = 3         -- CHOICE: candidate points made per wanted dispenser (after the monkeys' leftovers)
-- Message for the host when fewer dispensers fit than asked, or nil.
function M.disp_shortfall_message(placed, wanted)
  if placed >= wanted then return nil end
  return string.format("Placed %d of %d cookie dispensers: not enough free spots on this map.", placed, wanted)
end

-- Message for the host when fewer monkeys fit than asked (tiny map / few points), or nil.
function M.shortfall_message(placed, wanted, nav)
  if placed >= wanted then return nil end
  local tip = nav and "" or " Generate a navmesh (round menu) for more places."
  return string.format("Only %d of %d monkeys found a free spot on this map.%s", placed, wanted, tip)
end

return M
