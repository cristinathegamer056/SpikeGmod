-- Super Hoop rules (core/hoop.lua) and the movement core's hoop block (core/movement.lua, helper/hoop). docs/hoop.md.
local H = dofile("addon/spikegmod/lua/spikegmod/core/hoop.lua")
local Mv = dofile("addon/spikegmod/lua/spikegmod/core/movement.lua")

local function eq(a, b, msg) if a ~= b then error((msg or "") .. " expected " .. tostring(b) .. " got " .. tostring(a), 2) end end
local function has(t, v) for _, x in ipairs(t) do if x == v then return true end end return false end
local T = {}

local function inp(t) t.allowed = t.allowed ~= false; t.anim = t.anim or "idle"; return t end

function T.charge_needs_the_old_counter_at_321()
  local h = H.new()
  -- 30 per tick of spin: c = 22, 44, ... (|sum| - 8)
  local n = 0
  repeat n = n + 1; H.step(h, inp({sum = 30})) until h.st == 1
  -- c after k ticks = 22 k; first old c >= 321 is 22 * 15 = 330, so state 1 on tick 16
  eq(n, 16); eq(h.first, true)
  eq(h.c, 330 + 22, "the tick that charges still adds its spin")
end

function T.charge_loses_8_per_tick_and_floors_at_0()
  local h = H.new()
  H.step(h, inp({sum = 100})); eq(h.c, 92)
  H.step(h, inp({sum = 0})); eq(h.c, 84)
  H.step(h, inp({sum = -20})); eq(h.c, 96, "|sum|: either spin direction")
  for _ = 1, 20 do H.step(h, inp({sum = 0})) end
  eq(h.c, 0)
end

function T.not_allowed_keeps_the_counter_and_zeroes_the_offset()
  local h = H.new()
  H.step(h, inp({sum = 100, m = 127, stickYaw = 0})); eq(h.c, 92); eq(h.ox, 63)
  H.step(h, inp({sum = 100, m = 127, stickYaw = 0, allowed = false})); eq(h.c, 92); eq(h.ox, 0); eq(h.oz, 0)
  assert(H.allowed(true, "run") and not H.allowed(true, "hurt") and not H.allowed(false, "idle"))
  assert(not H.allowed(true, "knock_lie") and not H.allowed(true, "trip"))
end

function T.offset_follows_the_stick_times_strength()
  local h = H.new()
  H.step(h, inp({sum = 0, m = 127, stickYaw = 90}))
  eq(h.ox, 0); eq(h.oz, 63)          -- (4096 * 127) >> 13 = 63 PSX
  H.step(h, inp({sum = 0, m = 64, stickYaw = 180}))
  eq(h.ox, -32); eq(h.oz, 0)
  local x, y = H.offsetGmod(h.ox, h.oz); eq(x, -8); eq(y, 0)
end

local function charged()
  local h = H.new()
  repeat H.step(h, inp({sum = 60})) until h.st == 1
  return h
end

function T.charged_decays_3_per_tick_and_ends_below_0()
  local h = charged()
  local c0 = h.c
  local o = H.step(h, inp({sum = 60})); eq(h.c, c0 - 3, "state 1 does not recharge (MEASURED)")
  eq(#o.bodies, 3)
  local n = 1
  while h.st == 1 do H.step(h, inp({})); n = n + 1 end
  eq(n, math.floor(c0 / 3) + 1)
  -- ~374 / 3 = 124 ticks = 4.1 s for a charge reached at the threshold
end

function T.charged_sounds_volume_and_rumble()
  local h = H.new()
  local started = {}
  repeat
    local o = H.step(h, inp({sum = 60}))
    for _, k in ipairs(o.start) do started[#started + 1] = k end
  until h.st == 1
  assert(has(started, "hoop_charged"))
  h.c = 323
  local o = H.step(h, inp({anim = "hoop_run"}))
  assert(has(o.start, "hoop_run"))
  eq(h.c, 320); eq(o.vol, 0.75); eq(o.rumble, 120)     -- (512 + 2560) / 4096; min(trunc(256 * 320 / 320), 120)
  h.c = 103
  o = H.step(h, inp({anim = "idle"}))
  eq(o.rumble, 80)                                      -- trunc(256 * 100 / 320)
  eq(o.vol, (512 + 800) / 4096)
  eq(H.volume(100), (512 + 800) / 4096); eq(H.volume(1000), 1)
  h.c = 2
  o = H.step(h, inp({}))
  eq(h.st, 0); eq(o.rumble, nil, "no rumble on the tick that ends it")
  o = H.step(h, inp({}))
  assert(has(o.stop, "hoop_charged") and has(o.stop, "hoop_run"))
end

function T.hits_knock_spike_back_and_cost_60_each()
  local h = charged()
  h.c = 300
  local o = H.step(h, inp({hits = {{cx = 4096, cy = 0}, {cx = 0, cy = 4096}}}))
  eq(h.c, 300 - 120 - 3)
  eq(o.knock.vx, -4096 * 32); eq(o.knock.vz, -4096 * 32); eq(o.knock.vy, -0x8000)
end

function T.hide_empties_the_charge()
  local h = charged()
  local o = H.step(h, inp({anim = "hide"}))
  eq(h.st, 0); eq(h.hidden, true); eq(o.rumble, nil)
end

function T.bodies_turn_256_per_tick_and_spread_by_0x514()
  local b = H.bodies(0, 256)
  eq(#b, 3)
  eq(b[1].x, 64); eq(b[1].y, 0)            -- cos(0) * 256 >> 14 = 64 PSX (16 u)
  eq(b[1].up, 128); eq(b[1].r, 128)
  local b2 = H.bodies(4, 256)               -- 4 ticks: 1024 = 90 deg
  eq(b2[1].x, 0); eq(b2[1].y, 64)
  local a2 = 0x514 * 2 * 2 * math.pi / 4096
  eq(b[3].cx, math.floor(4096 * math.cos(a2) + 0.5))
end

function T.touch_is_a_3d_sphere_test()
  assert(H.touches({x = 0, y = 0, z = 32, r = 32}, {x = 47, y = 0, z = 32, r = 16}))
  assert(not H.touches({x = 0, y = 0, z = 32, r = 32}, {x = 49, y = 0, z = 32, r = 16}))
  assert(not H.touches({x = 0, y = 0, z = 32, r = 32}, {x = 0, y = 0, z = 82, r = 16}))
  -- helper/hitshape: flat (EXE 0x80078338): a monkey (half 32) 60 u higher at 40 across is touched (a sphere missed)
  assert(H.touches({x = 0, y = 0, z = 32, r = 32}, {x = 40, y = 0, z = 92, r = 16, halfH = 32}))
  assert(not H.touches({x = 0, y = 0, z = 32, r = 32}, {x = 40, y = 0, z = 96.1, r = 16, halfH = 32}))
end

-- ---------------------------------------------------------------- poses
local function pose(h, core, t) return H.poseStep(h, core, t) end

function T.poses_from_idle_by_the_stick_direction()
  local dot, cross = H.stickVsFacing(0, 0); eq(dot, 4096); eq(cross, 0)
  dot, cross = H.stickVsFacing(90, 0); eq(cross, 4096)
  local cases = {{0, 128}, {180, 131}, {90, 134}, {-90, 137}}
  for _, c in ipairs(cases) do
    local h = H.new()
    local d, x = H.stickVsFacing(c[1], 0)
    eq(pose(h, "idle", {m = 100, dot = d, cross = x}), c[2], "stick yaw " .. c[1])
  end
  local h = H.new()
  local d, x = H.stickVsFacing(45, 0)      -- 45 deg: none of the 30-deg cones
  eq(pose(h, "idle", {m = 100, dot = d, cross = x}), nil)
  eq(pose(h, "idle", {m = 0, dot = 4096, cross = 0}), nil, "needs the strength")
  eq(pose(h, "idle", {spinning = true}), 140, "spin first")
end

function T.pose_start_hold_end_back_to_none()
  local h = H.new()
  local fwd = {m = 100, dot = 4096, cross = 0}
  eq(pose(h, "idle", fwd), 128)
  for _ = 1, 3 do eq(pose(h, "hoop", fwd), 128) end
  eq(pose(h, "hoop", fwd), 129, "4 frames of start")
  for _ = 1, 5 do eq(pose(h, "hoop", fwd), 129, "hold loops") end
  eq(pose(h, "hoop", {m = 0}), 130)
  for _ = 1, 3 do eq(pose(h, "hoop", {m = 0}), 130) end
  eq(pose(h, "hoop", {m = 0}), nil, "end -> idle")
  eq(H.SEQ[128], "hoop_fwd_start"); eq(H.SEQ[141], "hoop_run")
end

function T.hold_to_spin_and_spin_ends_when_the_spin_stops()
  local h = H.new()
  local fwd = {m = 100, dot = 4096, cross = 0}
  pose(h, "idle", fwd); for _ = 1, 4 do pose(h, "hoop", fwd) end
  eq(h.pose, 129)
  eq(pose(h, "hoop", {spinning = true, m = 100}), 140)
  for _ = 1, 20 do eq(pose(h, "hoop", {spinning = true}), 140, "14-frame loop") end
  eq(pose(h, "hoop", {}), nil)
  eq(pose(h, "walk", {spinning = true}), nil, "left the pose states")
end

-- ---------------------------------------------------------------- movement core
local function still() return {dx = 0, dy = 0, m = 0, class = 0} end
local function stick(yaw, m)
  local r = math.rad(yaw or 0)
  return {dx = math.cos(r), dy = math.sin(r), m = m or 127, class = 8}
end

function T.core_idle_with_a_pose_enters_hoop_and_back()
  local s = Mv.new(0)
  Mv.tick(s, {grounded = true, stick = still()})
  Mv.tick(s, {grounded = true, stick = still(), hoopPose = 140})
  eq(s.anim, "hoop")
  eq(s.vx, 0)
  Mv.tick(s, {grounded = true, stick = still(), hoopPose = 140})
  eq(s.anim, "hoop")
  Mv.tick(s, {grounded = true, stick = still()})
  eq(s.anim, "idle", "pose gone")
end

function T.core_spin_leaves_by_the_left_stick_or_jump()
  local s = Mv.new(0)
  Mv.tick(s, {grounded = true, stick = still(), hoopPose = 140})
  eq(s.anim, "hoop")
  Mv.tick(s, {grounded = true, stick = stick(0, 127), hoopPose = 140})
  eq(s.anim, "run", "row 140 cond 14 -> 5")
  s = Mv.new(0)
  Mv.tick(s, {grounded = true, stick = still(), hoopPose = 140})
  s.jumpPending = true
  Mv.tick(s, {grounded = true, stick = still(), hoopPose = 140})
  eq(s.anim, "jump_start", "row 140 cond 26 -> 8 action 1")
  assert(s.vy < 0)
  -- a direction pose (128) does not leave by the stick: only 140 has those rows
  s = Mv.new(0)
  Mv.tick(s, {grounded = true, stick = still(), hoopPose = 128})
  Mv.tick(s, {grounded = true, stick = stick(0, 127), hoopPose = 129})
  eq(s.anim, "hoop")
end

function T.core_hoop_run_is_63_psx_per_tick_with_an_instant_first_tick()
  local s = Mv.new(0)
  for _ = 1, 30 do Mv.tick(s, {grounded = true, stick = stick(0, 127)}) end
  eq(s.anim, "run")
  local runV = s.vx
  Mv.tick(s, {grounded = true, stick = stick(0, 127), hoopOn = true, hoopFirst = true})
  eq(s.anim, "hoop_run")
  eq(s.vx, 258560, "facing 4096 * 1010 >> 4 at once (EXE 0x80062364)")
  eq(s.hoopDashed, true)
  assert(s.vx > runV * 1.9, "about twice the run")
  s.hoopDashed = nil
  Mv.tick(s, {grounded = true, stick = still(), hoopOn = true})
  eq(s.anim, "hoop_run", "whatever the left stick")
  eq(s.vx, 258560); eq(s.hoopDashed, nil)
  Mv.tick(s, {grounded = true, stick = still()})
  eq(s.anim, "run", "row 141 cond -66 -> 5")
end

function T.core_hoop_run_turns_slowly_and_jumps()
  local s = Mv.new(0)
  Mv.tick(s, {grounded = true, stick = stick(0, 127)})
  Mv.tick(s, {grounded = true, stick = stick(0, 127), hoopOn = true})
  eq(s.anim, "hoop_run")
  Mv.tick(s, {grounded = true, stick = stick(90, 127), hoopOn = true})
  assert(math.abs(s.face - 0x71 * 360 / 4096) < 0.01, s.face)
  s.jumpPending = true
  Mv.tick(s, {grounded = true, stick = stick(0, 127), hoopOn = true})
  eq(s.anim, "jump_start")
  assert(s.vy < 0)
end

function T.core_hoop_run_falls_off_a_ledge()
  local s = Mv.new(0)
  Mv.tick(s, {grounded = true, stick = stick(0, 127)})
  Mv.tick(s, {grounded = true, stick = stick(0, 127), hoopOn = true})
  eq(s.anim, "hoop_run")
  for _ = 1, 10 do Mv.tick(s, {grounded = false, stick = stick(0, 127), hoopOn = true}) end
  eq(s.anim, "fall")
end

function T.core_knock_sets_fall_and_adds_velocity()
  local s = Mv.new(0)
  s.vx = 100000
  Mv.hoopKnock(s, -131072, 0, -0x8000)
  eq(s.anim, "fall"); eq(s.vx, 100000 - 131072); eq(s.vy, -0x8000)
  Mv.tick(s, {grounded = true, stick = still()})
  eq(s.anim, "fall", "rising: not caught by the ground")
end

function T.anim_names_and_classes()
  eq(Mv.CLASS.hoop, 0); eq(Mv.CLASS.hoop_run, 0)
  local P = dofile("addon/spikegmod/lua/spikegmod/core/anim_pick.lua")
  eq(P.GAIT_SEQ.hoop_run, "hoop_run")
  eq(H.FRAMES[140], 14); eq(H.FRAMES[141], 4)
  local A = {}
  for _, s in ipairs({"charged", "run"}) do A[s] = true end
  local au = {}
  local o = H.audio(au, true, false); assert(has(o.start, "hoop_charged") and not has(o.start, "hoop_run"))
  o = H.audio(au, true, true); assert(has(o.start, "hoop_run"))
  o = H.audio(au, true, false); eq(#o.stop, 0, "45 stops only in state 0")
  o = H.audio(au, false, false); eq(#o.stop, 2)
end

function T.ring_spin_and_scale()
  eq(H.ringScale(0), 1); eq(H.ringScale(512), 1.5)
  eq(H.ringYaw(0), 0)
  assert(math.abs(H.ringYaw(1) + 250 * 360 / 4096) < 1e-9)
end

return T
