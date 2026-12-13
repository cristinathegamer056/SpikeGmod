-- helper/stadium-map: Stadium Attack's hazards, slide and vanilla race course (pure Lua). Evidence: docs/stadium.md
-- (lava / slide MEASURED in the research copy s8; EXE rows 0x80062508, 0x8006262C) and docs/RACE.md (goal box, dash
-- zones). The data tables are hand-made stubs in the level data file's format (export.py level_extras), not game data.
local Mv = dofile("addon/spikegmod/lua/spikegmod/core/movement.lua")
local H = dofile("addon/spikegmod/lua/spikegmod/levels/hazards.lua")
local C = dofile("addon/spikegmod/gamemodes/spikerace/gamemode/core/sr_course.lua")
local AS = dofile("addon/spikegmod/lua/spikegmod/core/anim_state.lua")

local function eq(a, b, msg) if a ~= b then error((msg or "") .. " expected " .. tostring(b) .. " got " .. tostring(a), 2) end end
local function near(a, b, e, msg) if math.abs(a - b) > e then error((msg or "") .. ": " .. a .. " vs " .. b, 2) end end
local T = {}

local data = {
  volumes = {
    {kind = "lava", mins = {x = -1792, y = -1792, z = 760}, maxs = {x = -1152, y = -640, z = 776}, top = 776},
    {kind = "kill", mins = {x = -2560, y = -3584, z = 0}, maxs = {x = 2560, y = 3584, z = 64}, top = 64},
  },
  surfaces = {
    {mins = {x = 1024, y = 256}, maxs = {x = 1152, y = 384}, a = 448, bx = 0, by = 0.5, row = 7, word = 14},
  },
  course = {start = {x = 1389.75, y = -2631.75, z = 768}, yaw = 180,
            goal = {x = 1568, y = 2880, z = 640, hx = 192, hy = 192},
            dash = {{mins = {x = 768, y = -2432, z = 768}, maxs = {x = 896, y = -2304, z = 896}, axis = "x"}}},
}

-- ------------------------------------------------------------------ hazards (pure)
function T.lava_only_at_or_under_the_top()
  assert(H.lavaAt(data, {x = -1500, y = -1000, z = 768}), "feet on the column floor 8 u under the lava top")
  assert(H.lavaAt(data, {x = -1500, y = -1000, z = 777}), "the top + 1 u (float)")
  assert(not H.lavaAt(data, {x = -1500, y = -1000, z = 824}), "a platform 56 u above (224 PSX) is safe")
  assert(not H.lavaAt(data, {x = -1000, y = -1000, z = 768}), "outside the box")
end
function T.lava_landing_needs_ground_and_not_rising()
  local p = {x = -1500, y = -1000, z = 768}
  assert(H.lavaLanding(data, p, true, 0))
  assert(not H.lavaLanding(data, p, false, 0), "in the air")
  assert(not H.lavaLanding(data, p, true, -128 * 4096), "the bounce's first tick (still on the ground, rising)")
end
function T.kill_floor()
  assert(H.killAt(data, {x = 0, y = 0, z = 30}))
  assert(not H.killAt(data, {x = 0, y = 0, z = 65}))
end
function T.surface_row_on_the_slide_plane_only()
  local top = 448 + 0.5 * 300
  eq(H.surfaceRow(data, {x = 1100, y = 300, z = top}), 7)
  eq(H.surfaceRow(data, {x = 1100, y = 300, z = top + 4}), 7, "the ground trace's few units")
  eq(H.surfaceRow(data, {x = 1100, y = 300, z = top + 40}), 0, "over the slide, not on it")
  eq(H.surfaceRow(data, {x = 900, y = 300, z = top}), 0, "beside it")
  eq(H.surfaceRow(nil, {x = 0, y = 0, z = 0}), 0)
end
-- MEASURED in game (s9, bot on the slide): GMod's box hull (half width 12) rests on its uphill edge, so the feet sit
-- 12 * 0.5 = 6.0 u (+ the engine's float) above the plane at the centre: 994.2 over a top of 988.2.
function T.surface_row_hull_on_the_slope()
  local top = 448 + 0.5 * 300
  eq(H.surfaceRow(data, {x = 1100, y = 300, z = top + 6.03}, nil, 12), 7, "hull resting on the 1:2 slope")
  eq(H.surfaceRow(data, {x = 1100, y = 300, z = top + 6.03}), 0, "a point (no hull) 6 u up is not on it")
  eq(H.surfaceRow(data, {x = 1100, y = 300, z = top + 40}, nil, 12), 0, "still not 40 u over it")
end
function T.validate()
  assert(H.validate(data))
  assert(not H.validate({volumes = {{kind = "water", mins = {}, maxs = {}}}}))
  assert(not H.validate({surfaces = {{a = 1}}}))
  assert(H.validate({}), "a level without hazards")
end
function T.other_players_lava_period()
  assert(H.otherLavaDue(nil, 5))
  assert(not H.otherLavaDue(5, 6.9))
  assert(H.otherLavaDue(5, 7.2))
end

-- ------------------------------------------------------------------ Spike on the lava (core)
-- MEASURED: anim 77 for 15 ticks without moving, then vy -128 PSX/tick (-122.6 after the next tick's gravity) and
-- anim 43 (launch); one hit per landing.
function T.lava_reaction_then_bounce()
  local s = Mv.new()
  s.vx, s.vz = 20 * 4096, 0
  assert(Mv.lavaHit(s)); eq(s.anim, "lava")
  assert(not Mv.lavaHit(s), "no second hit while 77 plays")
  local ticks = 0
  while s.anim == "lava" and ticks < 40 do
    Mv.tick(s, {stick = {dx = 1, dy = 0, m = 128, class = 8}, grounded = true})
    ticks = ticks + 1
    if s.anim == "lava" then eq(s.vx, 0, "stand still (motion 8)"); eq(s.vz, 0) end
  end
  eq(s.anim, "launch"); near(ticks, 16, 1, "15 ticks of 77")
  eq(s.vy, Mv.LAVA_VY)
  Mv.tick(s, {stick = {dx = 0, dy = 0, m = 0, class = 0}, grounded = true})
  assert(s.vy < 0, "rising: the ground does not catch the bounce")
  near(s.vy / 4096, -128 + Mv.GRAVT * 128 / 4096, 0.01)
  eq(Mv.CLASS.lava, 13); eq(AS.REACT_SEQ.lava, "anim_77")
end

-- ------------------------------------------------------------------ the slide (rows 6 / 7)
-- MEASURED: on the 1:2 ramp (g 256) vz grows +3.5 PSX/tick each tick up to the clamp 64, anim 66 all the way, the
-- stick does nothing.
function T.slide_accelerates_measured_rate()
  local s = Mv.new()
  local g = {gx = 0, gz = 256, row = 7}
  local prev
  for k = 1, 30 do
    Mv.tick(s, {stick = {dx = 1, dy = 0, m = 128, class = 8}, grounded = true, ground = g})
    eq(s.anim, "wall_stop", "anim 66 on the slide (tick " .. k .. ")")
    near(s.vx, 0, 1e-9, "the stick does nothing")
    if prev and k > 2 and s.vz < Mv.VMAX_XZ then near((s.vz - prev) / 4096, 3.5, 0.01, "vz +3.5 PSX/tick (tick " .. k .. ")") end
    prev = s.vz
  end
  for _ = 1, 30 do Mv.tick(s, {stick = {dx = 0, dy = 0, m = 0, class = 0}, grounded = true, ground = g}) end
  eq(s.vz, Mv.VMAX_XZ, "the per-axis clamp 64")
end
function T.slide_then_flat_ground_stops_in_66_then_67()
  local s = Mv.new()
  for _ = 1, 20 do Mv.tick(s, {stick = {dx = 0, dy = 0, m = 0, class = 0}, grounded = true, ground = {gx = 0, gz = 256, row = 7}}) end
  local n = 0
  while s.anim == "wall_stop" and n < 100 do
    Mv.tick(s, {stick = {dx = 0, dy = 0, m = 0, class = 0}, grounded = true, ground = {gx = 0, gz = 0, row = 0}})
    n = n + 1
  end
  eq(s.anim, "wall_stop_end", "|v| <= 4 -> 67")
end

-- ------------------------------------------------------------------ the vanilla race course
function T.vanilla_course_shape()
  local c = C.vanilla(data.course)
  assert(c.vanilla); eq(c.course.gates, 1, "no checkpoints: the goal is the finish")
  eq(#c.points, 2); eq(c.points[1].x, 1389.75); eq(c.points[2].y, 2880)
  near(c.start_dir.x, -1, 1e-9, "facing -x"); near(c.start_dir.y, 0, 1e-9)
  eq(#c.rings, 1); eq(c.rings[1].dir.x, 1); eq(c.rings[1].pos.x, 832); eq(c.rings[1].pos.z, 832)
end
function T.goal_box_is_flat_and_strict()
  local g = C.vanilla(data.course).goal
  assert(C.in_goal(g, {x = 1568, y = 2880, z = -5000}), "no height test")
  assert(C.in_goal(g, {x = 1568 + 191.9, y = 2880, z = 640}))
  assert(not C.in_goal(g, {x = 1568 + 192, y = 2880, z = 640}), "strict |dx| < half")
end
function T.dash_box_and_segments()
  local b = data.course.dash[1]
  assert(C.in_box(b, {x = 768, y = -2432, z = 768}), "inclusive edges")
  assert(not C.in_box(b, {x = 800, y = -2400, z = 900}), "above the box")
  -- a 48 u race-tick step that jumps over the box's middle still counts
  assert(C.segment_hits(function(p) return C.in_box(b, p) end, {x = 920, y = -2368, z = 770}, {x = 740, y = -2368, z = 770}))
  assert(not C.segment_hits(function(p) return C.in_box(b, p) end, {x = 920, y = -2000, z = 770}, {x = 740, y = -2000, z = 770}))
end

return T
