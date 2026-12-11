-- Sky Flyer: the movement core's flyer block (core/movement.lua, helper/flyer), core/flyer.lua (sounds, model), the
-- gesture engine's activity (core/gesture.lua), the camera's class-5 rules (core/camera.lua) and the anim picker
-- (core/anim_state.lua). docs/flyer.md.
local Mv = dofile("addon/spikegmod/lua/spikegmod/core/movement.lua")
local F = dofile("addon/spikegmod/lua/spikegmod/core/flyer.lua")
local G = dofile("addon/spikegmod/lua/spikegmod/core/gesture.lua")
local Cam = dofile("addon/spikegmod/lua/spikegmod/core/camera.lua")
local AS = dofile("addon/spikegmod/lua/spikegmod/core/anim_state.lua")

local function eq(a, b, msg) if a ~= b then error((msg or "") .. " expected " .. tostring(b) .. " got " .. tostring(a), 2) end end
local T = {}

local function still() return {dx = 0, dy = 0, m = 0, class = 0} end
local function stick(m, yaw)
  local r = math.rad(yaw or 0)
  return {dx = math.cos(r), dy = math.sin(r), m = m, class = Mv.stickClass(m)}
end
local SPIN = {spin = true, sum = 30, act = 1500}      -- a fast circle: spinning, |sum| >= 21, activity >= 801
local SLOW = {spin = true, sum = 15, act = 900}       -- spinning, but |sum| < 21: no take-off
local QUIET = {spin = false, sum = 0, act = 0}

-- One tick with the ground under Spike while vy >= 0 and he has not risen (z = height above the ground, PSX).
local function run(s, n, fly, st, z)
  z = z or 0
  local dz = {}
  for i = 1, n do
    Mv.tick(s, {grounded = z <= 0 and s.vy >= 0, stick = st or still(), fly = fly})
    local _, iy = Mv.stepInts(s)
    z = z - iy
    if z < 0 then z = 0 end
    dz[i] = -iy
  end
  return z, dz
end

function T.spin_at_idle_then_fast_spin_takes_off()
  local s = Mv.new(0)
  Mv.tick(s, {grounded = true, stick = still(), fly = SLOW})
  eq(s.anim, "fly_spin", "idle + cond 5 -> 128")
  for _ = 1, 4 do Mv.tick(s, {grounded = true, stick = still(), fly = SLOW}) end
  eq(s.anim, "fly_spin", "|sum| < 21: cond 34 is false")
  Mv.tick(s, {grounded = true, stick = still(), fly = SPIN})
  eq(s.anim, "fly_takeoff", "cond 34 -> 131 + action 6")
  eq(s.vy, -1900 * 128, "action 6 vy = 0, then action 7's lift TOBUP << 7 on the same tick")
  eq(s.flyN, 1); eq(s.flyRumble, "flyer_lift", "the lift's SetRumble(1, 140, 5) replaces action 6's (255, 20)")
  Mv.tick(s, {grounded = false, stick = still(), fly = SPIN})
  eq(s.vy, -243200 + 173 * 128 - 120 * 128, "then gravity + TOBDM << 7 a tick")
  eq(s.flyRumble, "flyer_glide")
end

function T.ground_flight_rises_1077_then_glides_20_per_tick()
  -- MEASURED (build/archive/gadgetsstudy-scratch/L_6_fly.json): rise 1077 PSX (y -1536 -> -2613), then 20/tick down
  local s = Mv.new(0)
  run(s, 1, SPIN)                                      -- idle -> 128
  local z, dz = run(s, 1, SPIN)                        -- 128 -> 131 (take-off tick moves 59)
  eq(s.anim, "fly_takeoff"); eq(dz[1], 59)
  local top, n = z, 1
  for _ = 1, 80 do
    local d
    z, d = run(s, 1, SPIN, nil, z)
    if z > top then top = z; n = n + 1 end
  end
  eq(top, 1077, "vanilla rise"); eq(n, 36, "rising ticks")
  local _, d = run(s, 5, SPIN, nil, z)
  for i = 1, 5 do eq(d[i], -20, "glide: vy capped at TOBLT << 5 = 84800 (20.7, whole units 20)") end
  eq(s.anim, "fly")
  eq(s.vy, 2650 * 32)
end

function T.takeoff_anim_5_ticks_then_flying_loop()
  local s = Mv.new(0)
  run(s, 2, SPIN)
  eq(s.anim, "fly_takeoff")
  for _ = 1, 4 do run(s, 1, SPIN, nil, 100); eq(s.anim, "fly_takeoff") end
  run(s, 1, SPIN, nil, 100); eq(s.anim, "fly", "131: 5 frames -> 132")
  for _ = 1, 30 do run(s, 1, SPIN, nil, 500); eq(s.anim, "fly", "132 loops while cond 62 holds") end
end

function T.stop_spinning_falls_and_spinning_again_glides_without_a_new_lift()
  local s = Mv.new(0)
  local z = run(s, 10, SPIN)
  eq(s.anim, "fly")
  z = run(s, 1, QUIET, nil, z)
  eq(s.anim, "fall", "132: cond -62 -> 36 (fall)")
  local vy0 = s.vy
  run(s, 1, QUIET, nil, z)
  eq(s.vy, vy0 + 173 * 128, "fall: plain gravity")
  run(s, 1, {spin = false, sum = 0, act = 900}, nil, z)
  eq(s.anim, "fly_takeoff", "36: cond 62 (activity >= 801 alone) -> 131, no action")
  eq(s.flyN, 1, "the counter stays past FLY_T: no second lift")
  eq(s.flyRumble, "flyer_glide")
end

function T.activity_alone_keeps_flying_and_its_threshold_is_801()
  local s = Mv.new(0)
  local z = run(s, 10, SPIN)
  run(s, 3, {spin = false, sum = 0, act = 801}, nil, z)
  eq(s.anim, "fly", "act 801 >= 0x321")
  run(s, 1, {spin = false, sum = 0, act = 800}, nil, z)
  eq(s.anim, "fall")
end

function T.quiet_stick_during_takeoff_caps_the_sink_at_0()
  -- action 7: |sum| <= 7 and activity < 801 -> cap 0 (no rows leave 131 on a quiet stick)
  local s = Mv.new(0)
  run(s, 2, SPIN)
  s.vy = 4096 * 3                                       -- pretend it sinks
  Mv.tick(s, {grounded = false, stick = still(), fly = QUIET})
  eq(s.anim, "fly_takeoff"); eq(s.vy, 0)
  s.vy = 4096 * 30
  Mv.tick(s, {grounded = false, stick = still(), fly = {spin = false, sum = 8, act = 0}})
  eq(s.vy, 2650 * 32, "|sum| 8: the TOBLT cap")
end

function T.jump_and_double_jump_take_off_without_the_lift()
  local s = Mv.new(0)
  s.jumpPending = true
  Mv.tick(s, {grounded = true, stick = still()})
  eq(s.anim, "jump_start")
  Mv.tick(s, {grounded = false, stick = still(), fly = SLOW})
  eq(s.anim, "fly_takeoff", "8 / 9 / 10: cond 5 (any spin) -> 131 + action 35")
  eq(s.vy, -5550 * 32 - 120 * 128, "TOBJP << 5, then action 7 (counter = FLY_T: TOBDM)")
  local d = Mv.new(0)
  d.anim, d.vy = "djump", 0
  Mv.tick(d, {grounded = false, stick = still(), fly = SLOW})
  eq(d.anim, "fly_takeoff", "54: cond 5 -> 131 + action 36")
  eq(d.vy, -4440 * 32 - 120 * 128)
  local w = Mv.new(0)
  w.anim, w.vy = "djump_start", 0
  Mv.tick(w, {grounded = false, stick = still(), fly = SPIN})
  eq(w.anim, "djump_start", "53 has no flyer row")
end

function T.gaits_while_spinning()
  local s = Mv.new(0)
  Mv.tick(s, {grounded = true, stick = stick(40), fly = SPIN})
  eq(s.anim, "walk", "walk (2) has no flyer row")
  for _ = 1, 3 do Mv.tick(s, {grounded = true, stick = stick(40), fly = SPIN}) end
  eq(s.anim, "walk")
  local j = Mv.new(0)
  Mv.tick(j, {grounded = true, stick = stick(100), fly = SLOW})
  eq(j.anim, "fly_spin_walk", "idle -> jog (main row) -> 129 (flyer row) in one tick")
  Mv.tick(j, {grounded = true, stick = stick(127), fly = SLOW}); eq(j.anim, "fly_spin_run", "cond 15")
  Mv.tick(j, {grounded = true, stick = stick(100), fly = SLOW}); eq(j.anim, "fly_spin_walk", "cond 17")
  Mv.tick(j, {grounded = true, stick = still(), fly = SLOW}); eq(j.anim, "fly_spin", "cond 12")
  Mv.tick(j, {grounded = true, stick = stick(127), fly = SLOW}); eq(j.anim, "fly_spin", "128 has no gait rows")
  Mv.tick(j, {grounded = true, stick = still(), fly = {spin = false, sum = 0, act = 2000}})
  eq(j.anim, "idle", "cond -5 -> 0 (activity does not hold the spin)")
  local r = Mv.new(0)
  for _ = 1, 8 do Mv.tick(r, {grounded = true, stick = stick(127), fly = nil}) end
  eq(r.anim, "run")
  Mv.tick(r, {grounded = true, stick = stick(127), fly = SLOW}); eq(r.anim, "fly_spin_run")
  Mv.tick(r, {grounded = true, stick = stick(127), fly = SPIN}); eq(r.anim, "fly_takeoff", "from 130")
end

function T.spin_walk_and_run_move_like_walk_and_run()
  local s = Mv.new(0)
  for _ = 1, 20 do Mv.tick(s, {grounded = true, stick = stick(100), fly = SLOW}) end
  eq(s.anim, "fly_spin_walk"); eq(Mv.trunc(s.vx / 4096), 12, "motion 3: m / 8")
  for _ = 1, 20 do Mv.tick(s, {grounded = true, stick = stick(127), fly = SLOW}) end
  eq(s.anim, "fly_spin_run"); eq(Mv.trunc(s.vx / 4096), 31, "motion 4: run")
  for _ = 1, 20 do Mv.tick(s, {grounded = true, stick = stick(127), fly = SLOW}) end
  eq(s.anim, "fly_spin_run", "loops (10 f)")
  local i = Mv.new(0)
  i.vx = 30 * 4096
  Mv.tick(i, {grounded = true, stick = still(), fly = SLOW})
  eq(i.anim, "fly_spin")
  for _ = 1, 10 do Mv.tick(i, {grounded = true, stick = still(), fly = SLOW}) end
  eq(i.vx, 0, "128: motion 0, slides to a stop")
end

function T.spin_loop_tick_skips_the_takeoff_check()
  -- 128: rows -5, 30 (-> 128), -5, 34: on the tick the 7-frame anim ends the loop row wins
  local s = Mv.new(0)
  Mv.tick(s, {grounded = true, stick = still(), fly = SLOW})       -- t = 1 after this tick
  for _ = 1, 6 do Mv.tick(s, {grounded = true, stick = still(), fly = SLOW}) end
  eq(s.anim, "fly_spin"); eq(s.t, 7)
  Mv.tick(s, {grounded = true, stick = still(), fly = SPIN})
  eq(s.anim, "fly_spin", "ended: loop row first"); eq(s.t, 1)
  Mv.tick(s, {grounded = true, stick = still(), fly = SPIN})
  eq(s.anim, "fly_takeoff")
end

function T.spin_walk_frames_count_at_m_over_128()
  local s = Mv.new(0)
  Mv.tick(s, {grounded = true, stick = stick(96), fly = SLOW})       -- m 96 (jog): 0.75 frame a tick
  eq(s.anim, "fly_spin_walk"); eq(s.t, 96 * 32)
  local n, last = 1, s.t
  repeat
    Mv.tick(s, {grounded = true, stick = stick(96), fly = SLOW}); n = n + 1
    local wrapped = s.t < last
    last = s.t
  until wrapped or n > 100
  -- 16 frames x 4096 = 65536 reached after 22 ticks (22 x 3072 = 67584); the 23rd tick takes the loop row
  eq(n, 23); eq(s.anim, "fly_spin_walk"); eq(s.t, 96 * 32)
  eq(Mv.gaitRate("fly_spin_walk", 64), 0.5)
end

function T.flying_steers_with_the_left_stick()
  local s = Mv.new(0)
  local z = run(s, 10, SPIN)
  eq(s.anim, "fly")
  for _ = 1, 30 do run(s, 1, SPIN, stick(127, 90), 600) end
  -- motion 5: (127 * 4096 * 200) >> 10 = 101600 along the stick (not the facing); turn type 1 (0x71) to the stick
  eq(s.vx, 0); eq(s.vz, 101600)
  eq(Mv.trunc(s.vz / 4096), 24, "24.8 PSX/tick = 186 GMod u/s")
  eq(s.face, 90, "faced the stick")
  local t = Mv.new(0)
  run(t, 10, SPIN)
  run(t, 1, SPIN, stick(127, 90), 600)
  eq(t.face, 0x71 * 360 / 4096, "0x71 (9.9 deg) a tick")
  local tx, tz = Mv.flyTarget(4096, 0, 64)
  eq(tx, 51200); eq(tz, 0)
end

function T.landing_and_ground_pound()
  local s = Mv.new(0)
  run(s, 10, SPIN)
  s.vy = 84800
  Mv.tick(s, {grounded = true, stick = still(), fly = SPIN})
  eq(s.anim, "fly_land", "132 + cond 19 (on the ground) -> 133")
  for _ = 1, 10 do Mv.tick(s, {grounded = true, stick = still(), fly = SPIN}); eq(s.anim, "fly_land") end
  Mv.tick(s, {grounded = true, stick = still(), fly = SPIN})
  eq(s.anim, "idle", "11 frames -> 0")
  local p = Mv.new(0)
  run(p, 10, SPIN)
  Mv.tick(p, {grounded = false, stick = still(), fly = SPIN, l3 = true})
  eq(p.anim, "pound_start", "132 + cond 11 (L3, no stick) -> 21")
end

function T.put_away_mid_flight_falls()
  local s = Mv.new(0)
  run(s, 10, SPIN)
  Mv.tick(s, {grounded = false, stick = still()})
  eq(s.anim, "fall", "CHOICE: no flyer -> fall")
  local g = Mv.new(0)
  run(g, 1, SPIN)
  Mv.tick(g, {grounded = true, stick = still()})
  eq(g.anim, "idle")
end

function T.classes_air_and_frames()
  eq(Mv.CLASS.fly_takeoff, 5); eq(Mv.CLASS.fly, 5); eq(Mv.CLASS.fly_spin_walk, 2); eq(Mv.CLASS.fly_spin, 0)
  assert(Mv.AIR.fly and Mv.AIR.fly_takeoff and not Mv.AIR.fly_spin and not Mv.AIR.fly_land)
  eq(Mv.FRAMES.fly_spin, 7); eq(Mv.FRAMES.fly, 20); eq(Mv.FRAMES.fly_land, 11)
  assert(Mv.flyCond(SPIN, 34) and not Mv.flyCond(SLOW, 34) and Mv.flyCond({act = 801}, 62))
end

-- ------------------------------------------------------------------ core/flyer.lua
function T.sounds_follow_the_anim_with_a_one_tick_gap()
  local st = {}
  local o = F.audio(st, "idle"); eq(#o.start + #o.stop, 0)
  o = F.audio(st, "fly_spin"); eq(o.start[1], "flyer_spin")
  o = F.audio(st, "fly_spin_run"); eq(#o.start + #o.stop, 0, "128-130 keep 29")
  o = F.audio(st, "fly_takeoff"); eq(o.stop[1], "flyer_spin"); eq(#o.start, 0, "state 1 -> 0 only")
  o = F.audio(st, "fly_takeoff"); eq(o.start[1], "flyer_fly", "next tick: 30")
  o = F.audio(st, "fly"); eq(#o.start + #o.stop, 0)
  o = F.audio(st, "fly_land"); eq(o.stop[1], "flyer_fly")
  o = F.audio(st, "fly_land"); eq(#o.start, 0, "133 is silent")
  F.audio(st, 129)
  o = F.audioStop(st); eq(o.stop[1], "flyer_spin"); eq(st.s, 0)
end

function T.model_choice()
  eq(F.model("fly_takeoff"), "flyer_blur"); eq(F.model("fly"), "flyer_blur")
  for _, a in ipairs({"idle", "fly_spin", "fly_spin_walk", "fly_spin_run", "fly_land", "run"}) do eq(F.model(a), "flyer") end
end

-- ------------------------------------------------------------------ core/gesture.lua activity
function T.activity_is_the_rings_path_length_with_the_wrap_pair()
  local g = G.new()
  eq(G.activity(g), 0)
  G.sample(g, 127, 0)                     -- raw 127 -> m 125, processed (125, 0)
  local p = g.ring[g.idx]
  eq(p[1], 125)
  eq(G.activity(g), 125, "only the wrap pair newest -> oldest (0, 0)")
  G.sample(g, 127, 0)
  eq(G.activity(g), 250, "wrap (125,0)->(0,0) + (0,0)->(125,0); the equal pair (newest-1 -> newest) is excluded")
  G.sample(g, 0, 127)
  -- ring: (125,0) (125,0) (0,125): wrap (0,125)->(0,0) 125 + (0,0)->(125,0) 125 + (125,0)->(125,0) 0;
  -- (125,0)->(0,125), the (newest-1)->newest pair, is not counted
  eq(G.activity(g), 250)
  -- circles at the rim, 120 samples (60 Hz): 12 / turn (0.2 s) -> 3374 and |sum| 33 (take-off); 20 / turn -> 1948, |sum| 18
  -- (0.33 s: no take-off, keeps flying); 60 / turn (1 s) -> 945 (still >= 801); 80 / turn (1.33 s) -> 736 (falls)
  local function circ(per)
    local g2 = G.new()
    for _, s in ipairs(G.circleSamples(per, 120, 1)) do G.sample(g2, s[1], s[2]) end
    return G.activity(g2), math.abs(g2.sum)
  end
  local a, sum = circ(12); eq(a, 3374); eq(sum, 33); assert(sum >= Mv.FLY_SPIN_FAST)
  a, sum = circ(20); eq(a, 1948); assert(sum < Mv.FLY_SPIN_FAST and a >= Mv.FLY_ACT)
  a = circ(60); assert(a >= Mv.FLY_ACT, a)
  a = circ(80); assert(a < Mv.FLY_ACT, a)
end

-- ------------------------------------------------------------------ core/camera.lua class 5
function T.camera_class5_sinking_moves_target_down_and_eye_up()
  if not Cam.new then return end
  local function go(class, vy)
    local inp = {pos = {x = 0, y = 0, z = 0}, face = {x = 4096, z = 0}, vel = {x = 0, y = vy, z = 0}, class = class}
    local st = Cam.new(inp)
    Cam.step(st, inp)
    for _ = 1, 3 do Cam.step(st, inp) end
    return st
  end
  local a, b = go(5, 20), go(0, 20)
  assert(a.tgt.y > b.tgt.y, "class 5 falling: target lower (y down)")
  assert(a.eye.y < b.eye.y, "and the eye higher")
  local c, d = go(5, -20), go(0, -20)
  eq(c.tgt.y, d.tgt.y, "rising: no change"); eq(c.eye.y, d.eye.y)
  eq(Cam.FLY_SINK_SHIFT, 64); eq(Cam.FLY_TOP_Y, 0x30); eq(Cam.CLASS_FLY, 5)
end

-- ------------------------------------------------------------------ core/anim_state.lua
function T.anim_state_plays_the_flyer_sequences()
  local base = function() return "idle", 1, true end
  local n, r, l = AS.pick({gait = "fly", speed = 0}, base); eq(n, "fly"); eq(r, 1); eq(l, true)
  n, r, l = AS.pick({gait = "fly_takeoff", speed = 0}, base); eq(n, "fly_takeoff"); eq(l, false)
  n, r, l = AS.pick({gait = "fly_spin_walk", gaitM = 64, speed = 0}, base); eq(n, "fly_spin_walk"); eq(r, 0.5); eq(l, true)
  n = AS.pick({gait = "fly_land", speed = 0}, base); eq(n, "fly_land")
  for k, v in pairs(Mv.FLY_SEQ) do eq(AS.FLY_SEQ[k], v, k) end
end

return T
