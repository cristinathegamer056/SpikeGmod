local F = dofile("addon/spikegmod/lua/spikegmod/core/flee.lua")
local function near(a, b) if math.abs(a - b) > 1e-6 then error("expected " .. b .. " got " .. a, 2) end end
local T = {}
function T.moves_away_from_threat()
  local p = F.flee_target({x = 100, y = 0, z = 5}, {x = 0, y = 0, z = 5}, 400)
  near(p.x, 500); near(p.y, 0); near(p.z, 5)
end
function T.ignores_height_in_direction()
  local p = F.flee_target({x = 0, y = 0, z = 50}, {x = 0, y = -10, z = 0}, 100)
  near(p.x, 0); near(p.y, 100); near(p.z, 50)
end
function T.distance_is_exact_diagonal()
  local p = F.flee_target({x = 3, y = 4, z = 0}, {x = 0, y = 0, z = 0}, 10)
  near(p.x, 3 + 6); near(p.y, 4 + 8)
end
function T.coincident_picks_a_direction()
  local p = F.flee_target({x = 1, y = 1, z = 0}, {x = 1, y = 1, z = 0}, 50)
  near(p.x, 51); near(p.y, 1)
end
function T.clamp_dt()
  near(F.clamp_dt(0.05, 0.5), 0.05); near(F.clamp_dt(3, 0.5), 0.5)
  near(F.clamp_dt(-1, 0.5), 0); near(F.clamp_dt(nil, 0.5), 0)
end
function T.limit_angles_vanilla()
  near(F.avoid_angle(100), 50 * 360 / 4096); near(F.avoid_angle(800), 50); near(F.avoid_angle(1400), 25)
  near(F.avoid_angle(2000), 0); near(F.avoid_angle(5000), 0)
  near(F.limit_angle(100), 0x2AA * 360 / 4096); near(F.limit_angle(260), 60); near(F.limit_angle(1630), 30)
  near(F.limit_angle(3000), 0); near(F.limit_angle(4000), 0)
end
-- helper/monkeys2: the vanilla fallback chooser 0x80038A9C (no node scores in GMod)
local me, th = {x = 0, y = 0, z = 0}, {x = 100, y = 0, z = 0}
local C = {{x = 50, y = 10, z = 0}, {x = 0, y = 100, z = 0}, {x = -80, y = 5, z = 0}, {x = -60, y = -60, z = 0}}
function T.pick_flee_takes_the_most_away_neighbour()
  local p = F.pick_flee(me, th, C, function() return 0.99 end)   -- no early pick
  near(p.x, -80)
  near(F.toward_cos(me, th, {x = -10, y = 0, z = 0}), -1); near(F.toward_cos(me, th, {x = 0, y = 7, z = 0}), 0)
end
function T.pick_flee_early_five_percent_only_beyond_60_deg()
  -- rand % 100 < 5 takes the first neighbour (list order) more than 60 deg off Spike
  local p = F.pick_flee(me, th, C, function() return 0.01 end)
  near(p.x, 0); near(p.y, 100)                                     -- C[1] is 11 deg off: never early
  near(F.FLEE_EARLY_CHANCE, 0.05); near(F.FLEE_EARLY_COS, 0.5)
end
function T.pick_flee_forced_even_toward_spike()
  -- forced (0x8003B1F0 passes a1 = 1): with only neighbours toward Spike the least bad one is taken
  local p = F.pick_flee(me, th, {{x = 50, y = 10, z = 0}, {x = 50, y = 0, z = 0}}, function() return 0.99 end)
  near(p.y, 10)
  assert(F.pick_flee(me, th, {}, function() return 0 end) == nil)
end
function T.pick_flee_skips_where_it_came_from()
  local p = F.pick_flee(me, th, C, function() return 0.99 end, {x = -80, y = 0}, 20)
  near(p.x, -60)
end
function T.pick_flee_vertical_part_shrinks_the_cos()
  -- vectors are normalised in 3-D, the dot uses the ground plane only (0x800348CC)
  near(F.toward_cos(me, {x = 100, y = 0, z = 100}, {x = 10, y = 0, z = 0}), math.sqrt(0.5))
end
function T.wander_target_len()
  local p = F.wander_target({x = 10, y = 10, z = 3}, 100, function() return 0.25 end)
  near(p.x, 10); near(p.y, 110); near(p.z, 3)
end
-- [helper/monkeys3] node degree (GAME DATA, Fossil Field path graph) and sampling a node's worth of nav areas
function T.node_degree_distribution()
  assert(F.node_degree(0) == 2 and F.node_degree(68 / 198) == 2 and F.node_degree(69 / 198) == 3)
  assert(F.node_degree(0.9999) == 7)
  local sum = 0
  for i = 0, 1979 do sum = sum + F.node_degree((i + 0.5) / 1980) end
  assert(math.abs(sum / 1980 - 3.101) < 0.01, sum / 1980)
end
function T.sample_neighbours_distinct_and_bounded()
  local C = {}
  for i = 1, 20 do C[i] = {x = i, y = 0, z = 0} end
  local r = 0
  local s = F.sample_neighbours(C, 3, function() r = (r + 0.37) % 1; return r end)
  assert(#s == 3 and s[1] ~= s[2] and s[2] ~= s[3] and s[1] ~= s[3])
  assert(#F.sample_neighbours({C[1], C[2]}, 3, function() return 0.5 end) == 2)
  assert(#F.sample_neighbours({}, 3, function() return 0.5 end) == 0)
end
return T
