-- [helper/monkeyswim] core/monkey_swim.lua (pure) and the brain's water rules (vanilla, docs/monkeys_study.md 14).
local SW = dofile("addon/spikegmod/lua/spikegmod/core/monkey_swim.lua")
local B = dofile("addon/spikegmod/lua/spikegmod/core/monkey_brain.lua")
local T = {}
local function eq(a, b, m) if a ~= b then error((m or "") .. " expected " .. tostring(b) .. " got " .. tostring(a), 2) end end
local function near(a, b, e, m) if math.abs(a - b) > (e or 1e-6) then error((m or "") .. " expected " .. b .. " got " .. a, 2) end end

function T.swim_speed_is_twice_the_calm_walk()
  near(B.walk_speed(), 75)                          -- record +0x02 = 80 -> 75 u/s (common record)
  near(SW.speed(B.walk_speed("gunner")), 2 * B.walk_speed("gunner"))
  near(SW.speed(B.walk_speed()), 150)               -- EXE 0x8003BFCC: s = record +0x02 * 2 (20 PSX / tick)
  near(SW.clock_ratio(B.flee_speed(0), 75), 150 / 140.625, 1e-9)
  eq(SW.clock_ratio(0, 75), 1)
end

function T.swim_turns_at_the_crawl_rate_and_plays_range_11()
  eq(B.TURN_RATE[SW.GAIT], 0x16)
  eq(SW.SEQ, "swim")
  eq(SW.seq("flee", "flee", "flee"), "swim"); eq(SW.seq("walk", "walk", "walk"), "swim")
  eq(SW.seq("idle", "stand", "idle"), "swim", "CHOICE: no vanilla treading anim")
  eq(SW.seq("flinch", "stand", "flinch"), "flinch", "the class-1 flinch plays")
  eq(SW.rate("flee", 2), 2); eq(SW.rate("stand", 2), 0.5)
end

function T.depth_rule_has_hysteresis()
  eq(SW.swims(false, nil), false)
  eq(SW.swims(false, 20), false); eq(SW.swims(false, 24), true)
  eq(SW.swims(true, 20), true, "keeps swimming until shallower than LEAVE_DEPTH")
  eq(SW.swims(true, 15), false)
  near(SW.body_z(100), 100 - SW.SINK)
  eq(SW.surface_ok(-4, 0), true); eq(SW.surface_ok(-100, 0), false, "a deep drop is not swum into")
  eq(SW.surface_ok(200, 0), false)
end

function T.splash_on_every_change_and_ripples_10_of_50_ticks()
  eq(SW.splashes(false, true), true); eq(SW.splashes(true, false), true)
  eq(SW.splashes(true, true), false); eq(SW.splashes(nil, false), false)
  eq(SW.SPLASH_SOUND, "monkey_splash"); eq(SW.SPLASH_DELAY, 1)
  local n = 0
  for t = 0, 99 do if SW.ripple_now(t) then n = n + 1 end end
  eq(n, 20)
  eq(SW.ripple_ticks(nil, 5), 0); eq(SW.ripple_ticks(0, 9), 9); eq(SW.ripple_ticks(9, 49), 0); eq(SW.ripple_ticks(49, 52), 3)
end

-- brain: no attack picks or hops on swim edges (EXE 0x80037700 -> 0x80037888: the edge action returns first)
local function fleeing(profile, swimming)
  local s = 7
  local rng = function() s = (s * 1103515245 + 12345) % 2147483648; return s / 2147483648 end
  local b = B.new(rng, {profile = profile, fight = true})
  b.swimming = swimming
  local see = {nearestDist = 100, angle = 0, los = true, noise = 1}
  local modes = {}
  for _ = 1, 600 do local _, m = B.step(b, 0.1, see, {}); modes[m] = (modes[m] or 0) + 1; b.swimming = swimming end
  return modes
end
function T.no_attacks_or_hops_while_swimming()
  local land = fleeing("brawler", false)
  assert((land.attack or 0) > 0 or (land.hop or 0) > 0, "on land the brawler attacks or hops")
  local water = fleeing("brawler", true)
  eq(water.attack, nil); eq(water.hop, nil)
  assert((water.flee or 0) > 0)
end

function T.club_in_water_is_class_1_flinch_without_immunity()
  local b = B.new(function() return 0.5 end)
  b.swimming = true
  local ok, class = B.hit(b, "stun")
  eq(ok, true); eq(class, 1); eq(b.pending, "flinch"); eq(b.immune or 0, 0, "no club immunity (0x8004209C class 1)")
  local d = B.new(function() return 0.5 end)
  local ok2, class2 = B.hit(d, "stun")
  eq(ok2, true); eq(class2, nil); eq(d.pending, "stun")
end

function T.flee_segments_are_eaten_at_the_swim_speed()
  local function segAfter(swimming)
    local b = B.new(function() return 0.5 end)
    b.swimming = swimming
    b.state, b.cycle, b.segLeft, b.alerted = "flee", "flee", 1000, true
    b.cycleT, b.t, b.pt, b.runLen = 0, 0, 0, 1e9
    local see = {nearestDist = 0, angle = 0, los = true, noise = 1}
    local before = b.segLeft
    B.step(b, 0.1, see, {})
    return before - b.segLeft
  end
  near(segAfter(true), SW.speed(B.walk_speed()) * 0.1, 1e-6)   -- 150 u/s for 0.1 s
  near(segAfter(false), B.flee_speed(0) * 0.1, 1e-6)          -- 140.6 u/s next to Spike
end

-- [helper/monkeydive] the dive rule (CHOICE) and the dive choice (NOT VANILLA)
function T.dive_only_from_a_bank_into_deep_water()
  eq(SW.is_dive(-40, 0, 160), true, "a bank 40 u over deep water")
  eq(SW.is_dive(-4, 0, 60), false, "a low lip: walked (swum) into")
  eq(SW.is_dive(-40, 0, 10), false, "shallow: no dive")
  eq(SW.is_dive(nil, 0, nil), false)
  eq(SW.is_dive(-300, 0, 100), false, "deeper than the deepest leap down")
  eq(SW.seq("leap_land", "leap", "walk"), "leap_land", "the dive's landing plays out on the water")
end

function T.pick_water_flees_away_from_spike_with_its_chance()
  local cands = {{x = 100, y = 0, z = -40}, {x = -100, y = 0, z = -40}}
  local me, spike = {x = 0, y = 0}, {x = 200, y = 0}
  eq(SW.pick_water(cands, me, spike, function() return 0.99 end, SW.DIVE_SEEK_FLEE), nil, "chance not met")
  local w = SW.pick_water(cands, me, spike, function() return 0 end, SW.DIVE_SEEK_FLEE)
  eq(w.x, -100, "the water away from Spike")
  eq(SW.pick_water({cands[1]}, me, spike, function() return 0 end, 1), nil, "never toward Spike")
  eq(SW.pick_water({}, me, spike, function() return 0 end, 1), nil)
  assert(SW.pick_water(cands, me, nil, function() return 0.1 end, SW.DIVE_SEEK_WALK), "calm: some water")
  eq(SW.pick_water(cands, me, nil, function() return 0.2 end, SW.DIVE_SEEK_WALK), nil)
end

return T
