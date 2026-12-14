-- core/camera.lua (vanilla follow camera port), core/cam_ctl.lua and the client glue spikegmod/camera.lua.
-- Expected values are copied from the camera study logs (wt/camerastudy-scratch/*.json, MEASURED in the research
-- copy, Fossil Field; not in git) or follow from the code (EXE address named).
local C = dofile("addon/spikegmod/lua/spikegmod/core/camera.lua")
local K = dofile("addon/spikegmod/lua/spikegmod/core/cam_ctl.lua")
local T = {}

local FEET = {x = 1280, y = -1536, z = -3072}       -- dpad.json t1221: Spike at rest, facing +z
local function inp(t)
  t = t or {}
  t.pos = t.pos or {x = FEET.x, y = FEET.y, z = FEET.z}
  t.face = t.face or {x = 0, z = 4096}
  t.vel = t.vel or {x = 0, y = 0, z = 0}
  t.stick = t.stick or 0
  t.grounded = true
  return t
end
-- the logged rest state (dpad.json t1221)
local function rest()
  local st = C.new(inp())
  st.first = false
  st.eye, st.tgt = {x = 1280, y = -2034, z = -3890}, {x = 1280, y = -1759, z = -3041}
  st.dist, st.yaw, st.yawPrev, st.still = 846, 3072, 3072, 255
  return st
end
local function off(st) return C.signed(st.yaw - st.base) end
local function eq(a, b, msg) assert(a == b, (msg or "") .. ": got " .. tostring(a) .. ", want " .. tostring(b)) end
local function near(a, b, eps, msg) assert(math.abs(a - b) <= eps, (msg or "") .. ": got " .. a .. ", want " .. b) end

-- ------------------------------------------------------------------------------------------ helpers vs the game
function T.test_sqrt_is_the_games_table_sqrt()
  -- 849 apart at rest, but the rig stores 846 (MEASURED): libgte SquareRoot0 rounds down through its table
  eq(C.isqrt(849 * 849), 846, "sqrt 849^2")
  eq(C.isqrt(859 * 859), 858, "sqrt 859^2 (l1.json rest: 859 apart, dist 858)")
  eq(C.isqrt(0), 0); eq(C.isqrt(196 * 4096), 896)
end

function T.test_fov_matches_the_vanilla_vertical_view()
  near(C.VFOV, 52.5, 0.05, "vertical fov (MEASURED H 328, 240 lines, lens 0.742)")
  near(C.FOV, 66.6, 0.05, "GMod fov (4:3 horizontal with the same vertical)")
end

function T.test_gmod_frame_is_a_rotation_at_quarter_scale()
  local p = C.toPsx(10, 20, 30)
  eq(p.x, 40); eq(p.y, -120); eq(p.z, 80)
  local x, y, z = C.toGmod(p)
  eq(x, 10); eq(y, 20); eq(z, 30)
  eq(C.degToYaw(90), 1024); eq(C.yawToDeg(3072), 270)
end

-- ------------------------------------------------------------------------------------------ follow camera
function T.test_rest_pose_is_stable_and_matches_the_log()
  local st = rest()
  for _ = 1, 120 do C.step(st, inp()) end
  eq(st.eye.x, 1280); eq(st.eye.y, -2034, "eye 498 above the feet"); eq(st.eye.z, -3890)
  eq(st.tgt.x, 1280); eq(st.tgt.y, -1759, "target 223 above the feet"); eq(st.tgt.z, -3041)
  eq(st.dist, 846); eq(st.yaw, 3072)
end

function T.test_rest_pose_from_spawn()
  local st = C.new(inp())
  for _ = 1, 300 do C.step(st, inp()) end
  eq(st.eye.y - FEET.y, -498, "eye height (EXE -370-128; MEASURED 498)")
  eq(st.eye.x, FEET.x); eq(st.eye.z, FEET.z - 818, "eye behind Spike")
  -- the target's 1/16 smoothing truncates toward zero: it rests anywhere in a 15-unit band (223 seen in game)
  assert(st.tgt.y - FEET.y <= -223 and st.tgt.y - FEET.y >= -238, "target height " .. st.tgt.y - FEET.y)
  eq(st.dist, 846, "dist (MEASURED 846)")
  local pitch = math.deg(math.atan((st.tgt.y - st.eye.y) / (st.tgt.z - st.eye.z)))
  near(pitch, 17.9, 1.0, "pitch down (MEASURED 17.9)")
  eq(st.yaw, 3072, "behind Spike")
end

function T.test_dpad_right_turns_34_per_tick_like_the_log()
  local st = rest()
  for _ = 1, 29 do C.step(st, inp({right = true})) end
  eq(st.yaw, 4058, "yaw (dpad.json t1260)")
  eq(st.eye.x, 2120); eq(st.eye.y, -2034); eq(st.eye.z, -3134, "eye (dpad.json t1260)")
end

function T.test_recenter_waits_18_still_ticks_then_accelerates()
  local st = rest()
  for _ = 1, 30 do C.step(st, inp({right = true})) end
  eq(off(st), 1020, "offset after 30 D-pad ticks (dpad.json t1262: 1020)")
  for _ = 1, 17 do C.step(st, inp()) end
  eq(off(st), 1020, "still waiting at 17 still ticks")
  C.step(st, inp())
  eq(off(st), 1004, "first recenter tick 63/64 (dpad.json t1280: 1004)")
  local prev = 1004
  for _ = 1, 10 do C.step(st, inp()); local d = prev - off(st); assert(d >= 15 and d <= 17, d); prev = off(st) end
end

function T.test_dpad_up_down_heights_match_the_log()
  local st = rest()
  local want = {[1] = -546, [3] = -637, [4] = -680, [6] = -763, [8] = -840, [10] = -913, [11] = -948, [13] = -1012}
  for i = 1, 20 do
    C.step(st, inp({up = true}))
    if want[i] then eq(st.eye.y - FEET.y, want[i], "eye height after " .. i .. " up ticks (dpad.json)") end
  end
  eq(st.eye.y - FEET.y, -1011, "top (dpad.json: -1011)")
  eq(st.tgt.y, -1759, "target unchanged")
  -- down: with flat ground at the feet the eye stops 128 above it (EXE 0x80048F6C)
  local world = {ground = function() return FEET.y end}
  for _ = 1, 60 do C.step(st, inp({down = true}), world) end
  eq(st.eye.y, FEET.y - 128, "eye kept 128 above the ground")
  -- release: springs back toward 498 (1/32 per tick)
  for _ = 1, 200 do C.step(st, inp(), world) end
  near(st.eye.y - FEET.y, -498, 31, "back near 498 above the feet")
end

function T.test_l1_recenters_like_the_log()
  local st = rest()
  for _ = 1, 22 do C.step(st, inp({right = true})) end
  eq(off(st), 748, "setup: 748 off (l1.json at the press)")
  C.recenter(st)
  -- l1.json offsets with the countdown +0x32: 23 -> 748 is the press tick, then 21: 572, 19: 437, 18: 382,
  -- 16: 292, 15: 255, 13: 195, 12: 170, 11: 148, 10: 129, 8: 98
  local want = {[2] = 572, [4] = 437, [5] = 382, [7] = 292, [8] = 255, [10] = 195, [11] = 170, [12] = 148,
                [13] = 129, [15] = 98}
  for i = 1, 18 do
    C.step(st, inp())
    if want[i] then near(off(st), want[i], 1, "L1 offset after " .. i .. " ticks") end
  end
  near(st.dist, 987, 8, "dist 18 ticks after L1 (l1.json: 987)")
  for _ = 1, 40 do C.step(st, inp()) end
  assert(math.abs(off(st)) < 30, "behind Spike")
end

function T.test_running_at_the_camera_does_not_swing_it()
  -- toward.json: running straight at the camera, yaw stays 3072 (behind = the other way)
  local st = rest()
  local p = {x = FEET.x, y = FEET.y, z = FEET.z}
  for _ = 1, 20 do
    p.z = p.z - 30
    C.step(st, inp({pos = {x = p.x, y = p.y, z = p.z}, face = {x = 0, z = -4096}, vel = {x = 0, y = 0, z = -30},
                    stick = 128}))
  end
  eq(st.yaw, 3072, "camera did not swing round")
  assert(st.dist < 846, "pushed back toward the band: dist " .. st.dist)
end

function T.test_running_sideways_swings_behind_slowly()
  -- walkright.json: running across the view, the offset decays 1/64 per tick (~16/tick at ~1000)
  local st = rest()
  local p = {x = FEET.x, y = FEET.y, z = FEET.z}
  local offs = {}
  for i = 1, 30 do
    p.x = p.x + 30
    C.step(st, inp({pos = {x = p.x, y = p.y, z = p.z}, face = {x = 4096, z = 0}, vel = {x = 30, y = 0, z = 0},
                    stick = 128}))
    offs[i] = off(st)
  end
  for i = 2, 30 do assert(offs[i] <= offs[i - 1], "monotonic") end
  local rate = (offs[10] - offs[30]) / 20
  assert(rate >= 10 and rate <= 20, "swing rate " .. rate)
end

function T.test_blocked_eye_shrinks_then_recovers()
  local st = rest()
  local wall = true
  local world = {blocked = function() return wall end}
  -- the probe runs twice per blocked tick (EXE 0x8004A28C and 0x8004A364), the count must reach 5
  for i = 1, 2 do C.step(st, inp(), world); eq(st.pref, 1120, "no shrink on blocked tick " .. i) end
  local d0 = st.dist
  C.step(st, inp(), world)
  assert(st.pref < 1120, "3rd blocked tick shrinks (EXE 0x8004A2C0), pref " .. st.pref)
  near(st.pref, C.trunc(3 * d0 - 256 + 1120, 4) - 48, 0, "dist - 48 after the band push")
  for _ = 1, 40 do C.step(st, inp(), world) end
  eq(st.pref, 384, "floor 384 (EXE 0x180)")
  wall = false
  -- recovery needs 13 clear ticks counted while Spike is not standing still
  local p = {x = FEET.x, y = FEET.y, z = FEET.z}
  local prefs = {}
  for i = 1, 20 do
    p.z = p.z + 1
    C.step(st, inp({pos = {x = p.x, y = p.y, z = p.z}}), world)
    prefs[i] = st.pref
  end
  -- the clear count needs 13 (EXE 0x8004A398); it also counts twice per tick while the 6-tick "recently blocked"
  -- timer runs (second probe), so recovery starts after ~7 clear ticks
  local first
  for i = 1, 20 do if prefs[i] > 384 then first = i; break end end
  assert(first and first >= 6 and first <= 13, "recovery starts at clear tick " .. tostring(first))
  eq(prefs[first], C.trunc(3 * 384 + 1120, 4), "first recovery tick: 1/4 toward 1120")
  assert(prefs[20] > 1000, "recovering: " .. prefs[20])
end

function T.test_spawn_facing_x_settles_behind_spike()
  local f = {x = 4096, z = 0}
  local st = C.new(inp({face = f}))
  for _ = 1, 120 do C.step(st, inp({face = f})) end
  eq(st.yaw, 2048, "behind = -x")
  assert(st.eye.x < FEET.x - 800 and st.eye.x > FEET.x - 900, "eye behind (-x) Spike: " .. st.eye.x)
  eq(st.eye.z, FEET.z)
end

-- ------------------------------------------------------------------------------------------ look mode, blend
function T.test_look_mode_view_and_limits()
  local lk = C.lookNew(FEET, {x = 0, z = 4096})
  local e, t = C.lookView(lk)
  eq(e.y, FEET.y - 200, "eye 200 above the feet (l2b.json)"); eq(e.x, FEET.x); eq(e.z, FEET.z)
  eq(t.z, FEET.z + 2048, "target 2048 ahead"); eq(t.y, e.y - 100, "2.8 deg up")
  C.lookStep(lk, 1, 0)
  eq(lk.yaw, 1024 - 31, "stick right: 31 units/tick to the right")
  C.lookStep(lk, 0, 1)
  eq(lk.ty, -15, "stick up looks DOWN (inverted, MEASURED): (2*-100 + (-100 + 254)) / 3 (EXE)")
  local prev, steps = lk.ty, {}
  for _ = 1, 8 do C.lookStep(lk, 0, 1); steps[#steps + 1] = lk.ty - prev; prev = lk.ty end
  for _, d in ipairs(steps) do assert(d == 84 or d == 85, d) end          -- MEASURED ~84 units/tick
  for _ = 1, 60 do C.lookStep(lk, 0, 1) end
  eq(lk.ty, 1842, "eases into the 0x734 clamp (integer easing stops 2 short): 42 deg down (EXE; l2d.json 1838)")
  for _ = 1, 80 do C.lookStep(lk, 0, -1) end
  eq(lk.ty, -2746, "eye - 0xABC (2 short): 53 deg up (EXE; l2e stopped early)")
  -- no stick: the target stays (l2f.json)
  local hold = lk.ty; C.lookStep(lk, 0, 0); eq(lk.ty, hold)
  -- half tilt: half the rate (proportional, EXE)
  local lk2 = C.lookNew(FEET, {x = 0, z = 4096}); for _ = 1, 10 do C.lookStep(lk2, 0, 0.5) end
  local a = lk2.ty; C.lookStep(lk2, 0, 0.5); assert(math.abs(lk2.ty - a - 42) <= 1, lk2.ty - a)
  local f = C.lookFace(lk)
  near(math.deg(math.atan2(f.z, f.x)), C.yawToDeg(lk.yaw), 0.1, "Spike faces the look")
end

function T.test_blend_counter_and_mix()
  local bl = C.blendNew({x = 0, y = 0, z = 0}, {x = 128, y = 0, z = 0})
  local seq = {}
  for i = 1, 15 do C.blendStep(bl); seq[i] = bl.b end
  eq(table.concat(seq, ","), "72,54,40,30,22,16,12,9,6,4,3,2,1,0,0", "x3/4 from 96 (EXE 0x80047FF0 mode 2)")
  local b2 = C.blendNew({x = 0, y = 0, z = 0}, {x = 0, y = 0, z = 0})
  C.blendStep(b2)
  local e = C.blendApply(b2, {x = 128, y = -128, z = 0}, {x = 0, y = 0, z = 0})
  eq(e.x, 128 - 72); eq(e.y, -(128 - 72))
end

-- ------------------------------------------------------------------------------------------ cam_ctl
function T.test_fixed_ticks()
  local n, acc, a = K.ticks(0, 0.05, 1 / 30, 8)
  eq(n, 1); near(acc, 0.05 - 1 / 30, 1e-9); near(a, (0.05 - 1 / 30) * 30, 1e-9)
  n, acc = K.ticks(0, 5, 1 / 30, 8)
  eq(n, 8, "capped after a hitch")
end

function T.test_facing_rule()
  near(K.facing(10, 0, 100, false, 50, false), 90, 1e-9, "moving: velocity direction")
  eq(K.facing(10, 0, 0, false, 50, false), 10, "standing: keeps its facing")
  eq(K.facing(10, 0, 100, true, 50, false), 50, "swinging: the aim")
  eq(K.facing(10, 0, 0, false, 50, true), 50, "bot: eye yaw")
  eq(K.facing(nil, 0, 0, false, 50, false), 50, "first frame: eye yaw")
end

function T.test_inputs()
  local v = K.velToPsx(300, 0, -150)
  eq(v.x, 40); eq(v.y, 20); eq(v.z, 0)
  local m, x = K.stick(10000, -10000); eq(m, 128); eq(x, -128)
  m, x = K.stick(0, 0); eq(m, 0); eq(x, 0)
  local sx, sy = K.lookStick(100, 100); eq(sx, 1); eq(sy, 1)
  assert(K.mouseOrbit(10, 3, 0.022) < 0, "mouse right turns the view right (rig yaw down)")
  local p, y = K.viewAngles({x = 0, y = 0, z = 0}, {x = 400, y = -400, z = 0})
  near(p, -45, 1e-9, "looking up is negative pitch"); near(y, 0, 1e-9)
  local names = {}
  for _, a in ipairs(K.ACTIONS) do names[#names + 1] = a.name .. "=" .. a.key end
  eq(table.concat(names, " "),
    "cam_left=LEFTARROW cam_right=RIGHTARROW cam_up=UPARROW cam_down=DOWNARROW recenter=MOUSE3 look=G",
    "proposed default keys")
end

-- ------------------------------------------------------------------------------------------ Spike state overrides
-- helper/react: EXE 0x800495F4 (heights / distance per class), 0x8004A124 / 0x8004A5D4 / 0x8004A7D8 (class 4),
-- 0x80049F04 (step kick), 0x80048A00 / 0x80048BBC (shake).
local function settle(t, n)
  local st = rest()
  for _ = 1, n or 400 do C.step(st, inp(t())) end
  return st
end

function T.test_crawl_lowers_the_eye_and_pulls_in()
  local st = settle(function() return {class = 8} end)
  -- eye y settles at feet + eye param + bias; target at the usual height: eye 150 lower than idle
  local idle = settle(function() return {class = 1} end)
  near(st.eye.y - idle.eye.y, 150, 2, "crawl eye -220 vs -370")
  near(st.tgt.y, idle.tgt.y, 1, "target height unchanged")
  assert(st.dist <= C.CRAWL_PREF + C.BAND and st.dist < idle.dist, "pulled in toward 620 (band 620 +- 256): " .. st.dist)
  -- L1 does not pull the distance in class 8 (band path instead)
  local a = settle(function() return {class = 8} end)
  local d0 = a.dist
  C.recenter(a); C.step(a, inp({class = 8}))
  assert(a.dist >= d0 - 2, "no L1 pull while crawling")
end

function T.test_deep_water_follows_the_vertical_speed()
  local still = settle(function() return {class = 12, deep = true} end)
  near(still.tgt.y - FEET.y, C.H_BIAS, 2, "deep, vy 0: target at the feet (+ bias)")
  near(still.eye.y - FEET.y, C.H_BIAS, 2, "deep, vy 0: eye level with Spike")
  local sink = settle(function() return {class = 12, deep = true, vel = {x = 0, y = 8, z = 0}} end)
  near(sink.tgt.y - still.tgt.y, 256, 3, "sinking at 8/tick: target 256 lower (vy << 5)")
  near(sink.eye.y - still.eye.y, -64, 3, "eye 64 higher (-(vy << 3))")
  assert(sink.dist <= C.DEEP_PREF + C.BAND, "pref 660 band: " .. sink.dist)
end

function T.test_air_class_smooths_slower_and_never_pulls_in()
  local function run(class)
    local st = rest()
    for i = 1, 6 do C.step(st, inp({class = class, pos = {x = FEET.x, y = FEET.y - 40 * i, z = FEET.z}})) end
    return st
  end
  local jump, other = run(4), run(0)
  assert(jump.eye.y > other.eye.y and jump.tgt.y > other.tgt.y, "class 4 follows a rise more slowly")
  -- falling fast with Spike low on screen and facing away: the pull-in fires for other classes only
  local function fall(class)
    local st = rest()                                             -- facing away from the camera (toCam < 0)
    C.step(st, inp({class = class, pos = {x = FEET.x, y = FEET.y + 700, z = FEET.z}, vel = {x = 0, y = 40, z = 0}}))
    return st.dist                                                -- Spike 700 below: low on screen, falling 40/tick
  end
  local dj = fall(4)
  local dn = fall(0)
  assert(dj > dn, "no pull-in in class 4 (" .. dj .. " vs " .. dn .. ")")
end

function T.test_step_kick_classes()
  local function kick(class)
    local st = rest()
    C.step(st, inp({class = class, pos = {x = FEET.x, y = FEET.y - 32, z = FEET.z}}))
    return st.eyeKick
  end
  assert(kick(2) ~= 0 and kick(3) ~= 0 and kick(10) ~= 0, "walk / run / class 10 kick")
  eq(kick(1), 0, "idle (class 1) does not kick"); eq(kick(4), 0, "jump does not kick")
end

function T.test_shake_kinds_and_decay()
  local st = rest()
  C.shake(st, 0)
  eq(st.shake.n, 10); eq(st.shake.kind, 0)
  assert(math.abs(st.shake.y) == 4 and st.shake.x >= -2 and st.shake.x <= 1, "kind 0 ranges")
  local y0 = st.shake.y
  local e, t = C.shakeTick(st)
  eq(e.y, -y0, "negated each tick"); eq(t.y, C.trunc(3 * e.y, 2), "target 3/2")
  C.shake(st, 1)
  eq(st.shake.n, 11, "a stronger shake replaces it"); assert(math.abs(st.shake.y) == 8)
  C.shake(st, 0)
  eq(st.shake.kind, 1, "a weaker one is ignored while it runs")
  local n = 0
  while C.shakeTick(st) do n = n + 1 end
  eq(n, 11, "11 ticks")
  eq(st.shake.x, 0); eq(st.shake.y, 0, "halved to 0 in the last ticks (8 -> 4 -> 2 -> 1 -> 0)")
  eq(C.shakeTick(st), nil)
  C.shake(st, 2); assert(math.abs(st.shake.y) == 16 and st.shake.n == 12)
end

-- ------------------------------------------------------------------------------------------ client glue (stubbed GMod)
local Vmt = {}
Vmt.__index = Vmt
local function V(x, y, z) return setmetatable({x = x or 0, y = y or 0, z = z or 0}, Vmt) end
Vmt.__add = function(a, b) return V(a.x + b.x, a.y + b.y, a.z + b.z) end
Vmt.__sub = function(a, b) return V(a.x - b.x, a.y - b.y, a.z - b.z) end
Vmt.__unm = function(a) return V(-a.x, -a.y, -a.z) end
Vmt.__mul = function(a, b) if type(a) == "number" then a, b = b, a end return V(a.x * b, a.y * b, a.z * b) end
function Vmt:Angle()
  return {p = -math.deg(math.atan2(self.z, math.sqrt(self.x ^ 2 + self.y ^ 2))), y = math.deg(math.atan2(self.y, self.x)), r = 0}
end

local function loadGlue()
  local G = {hooks = {}, cmds = {}, keys = {}, t = 0}
  local saved = {}
  local names = {"SpikeGmod", "CreateClientConVar", "Vector", "Angle", "LerpVector", "MASK_SOLID_BRUSHONLY", "util",
    "RealTime", "CurTime", "hook", "concommand", "gui", "vgui", "input", "LocalPlayer", "IsValid", "OBS_MODE_NONE",
    "MOVETYPE_NOCLIP", "MOVETYPE_WALK", "IN_JUMP", "IN_DUCK", "IN_ATTACK", "IN_ATTACK2", "IN_FORWARD", "IN_BACK",
    "IN_MOVELEFT", "IN_MOVERIGHT", "bit", "GetConVarNumber", "SpikeGmodTB"}
  for _, k in ipairs(names) do saved[k] = _G[k] end
  local cv = {}
  CreateClientConVar = function(name, def)
    local o = {v = def}
    function o:GetBool() return tonumber(self.v) ~= 0 end
    function o:GetString() return self.v end
    function o:GetFloat() return tonumber(self.v) or 0 end
    cv[name] = o
    return o
  end
  Vector, LerpVector = V, function(a, x, y) return x + (y - x) * a end
  Angle = function(p, y, r) return {p = p, y = y, r = r} end
  MASK_SOLID_BRUSHONLY, OBS_MODE_NONE, MOVETYPE_NOCLIP, MOVETYPE_WALK = 1, 0, 8, 2
  IN_JUMP, IN_DUCK, IN_ATTACK, IN_ATTACK2, IN_FORWARD, IN_BACK, IN_MOVELEFT, IN_MOVERIGHT = 2, 4, 1, 2048, 8, 16, 512, 1024
  bit = {bor = function(...) local s = 0 for _, v in ipairs({...}) do s = s + v end return s end}
  GetConVarNumber = function(n) return n == "sensitivity" and 3 or 0.022 end
  util = {
    TraceLine = function(t) return {Hit = true, StartSolid = false, HitPos = V(t.start.x, t.start.y, 0)} end,
    TraceHull = function() return {Hit = false} end,
  }
  RealTime = function() return G.t end
  CurTime = function() return G.t end
  hook = {Add = function(ev, id, fn) G.hooks[ev] = fn end}
  concommand = {Add = function(n, fn) G.cmds[n] = fn end}
  gui = {IsGameUIVisible = function() return false end, IsConsoleVisible = function() return false end}
  vgui = {GetKeyboardFocus = function() return nil end}
  input = {GetKeyCode = function(n) return #n end, IsButtonDown = function(c) return G.keys[c] == true end}
  IsValid = function(e) return e ~= nil end
  local ply = {pos = V(0, 0, 0), vel = V(0, 0, 0), eye = {p = 0, y = 90, r = 0}, nw = {}, spike = true}
  function ply:GetPos() return self.pos end
  function ply:GetVelocity() return self.vel end
  function ply:EyeAngles() return self.eye end
  function ply:GetNWString(k, d) return self.nw[k] or d end
  function ply:IsBot() return false end
  function ply:Alive() return true end
  function ply:InVehicle() return false end
  function ply:GetObserverMode() return 0 end
  function ply:OnGround() return true end
  function ply:IsTyping() return false end
  function ply:GetMoveType() return 2 end
  function ply:SetRenderAngles(a) self.render = a end
  function ply:GetActiveWeapon() return self.wep end
  LocalPlayer = function() return ply end
  SpikeGmod = {Camera = C, CamCtl = K, IsSpike = function(p) return p.spike end,
               Controls = dofile("addon/spikegmod/lua/spikegmod/core/controls.lua")}
  SpikeGmodTB = nil
  G.mod = dofile("addon/spikegmod/lua/spikegmod/camera.lua")
  G.ply, G.cv = ply, cv
  G.restore = function() for _, k in ipairs(names) do _G[k] = saved[k] end end
  return G
end

local function fakeCmd(fwd, side)
  local c = {f = fwd, s = side, removed = 0}
  function c:GetForwardMove() return self.f end
  function c:GetSideMove() return self.s end
  function c:GetMouseX() return 0 end
  function c:ClearMovement() self.f, self.s = 0, 0; self.cleared = true end
  function c:RemoveKey(k) self.removed = k end
  function c:SetViewAngles(a) self.ang = a end
  function c:KeyDown(k) return self.down == true end
  function c:AddKey(k) self.added = (self.added or 0) + 1 end
  return c
end

local function withGlue(fn)
  local G = loadGlue()
  local ok, err = pcall(fn, G)
  G.restore()
  if not ok then error(err, 0) end
end

function T.test_glue_third_person_view_behind_spike()
  withGlue(function(G)
    local view
    for i = 1, 200 do G.t = i / 60; view = G.hooks.CalcView(G.ply, V(), {}, 75) end
    assert(view and view.drawviewer == true, "Spike drawn in third person")
    near(view.fov, 66.6, 0.05, "fov")
    -- Spike faces +y (eye yaw 90 on the first frame): camera behind him on -y, 124.5 up (498/4), ~212 back
    near(view.origin.z, 124.5, 0.6, "eye height (GMod units)")
    near(view.origin.y, -211.5, 4, "eye distance behind")
    near(view.origin.x, 0, 0.5)
    near(view.angles.p, 17.9, 1.5, "pitch down")
    local d = G.mod.Debug()
    assert(d.active and not d.look and d.drawself)
    assert(G.hooks.ShouldDrawLocalPlayer(G.ply) == true)
    assert(G.hooks.PreDrawViewModel(nil, G.ply) == true, "no view model for Spike")
    assert(G.hooks.HUDShouldDraw("CHudCrosshair") == false, "no crosshair (vanilla)")
  end)
end

function T.test_glue_shake_on_hard_landing_and_crawl_class()
  withGlue(function(G)
    local anim = "idle"
    G.ply.spike = true
    SpikeGmod.Movement = {State = function() return {anim = anim, class = C and (anim == "hard_land" and 13 or 1)} end,
                          FacingYaw = function() return 90 end}
    for i = 1, 200 do G.t = i / 60; G.hooks.CalcView(G.ply, V(), {}, 75) end
    assert(G.mod.S.rig.shake == nil, "no shake while idle")
    anim = "hard_land"
    G.t = G.t + 1 / 30; G.hooks.CalcView(G.ply, V(), {}, 75)
    local sh = G.mod.S.rig.shake
    assert(sh and sh.kind == 1 and sh.n <= 11 and sh.n >= 9, "hard landing starts shake kind 1")
    G.t = G.t + 1 / 30; G.hooks.CalcView(G.ply, V(), {}, 75)
    local n = G.mod.S.rig.shake.n
    G.t = G.t + 1 / 30; G.hooks.CalcView(G.ply, V(), {}, 75)
    eq(G.mod.S.rig.shake.n, n - 1, "no restart while the state lasts")
    SpikeGmod.Movement = nil
  end)
end

function T.test_glue_hit_leaves_look_mode()
  withGlue(function(G)
    local anim = "idle"
    SpikeGmod.Movement = {State = function() return {anim = anim, class = 1} end, FacingYaw = function() return 90 end}
    for i = 1, 60 do G.t = i / 60; G.hooks.CalcView(G.ply, V(), {}, 75) end
    G.mod.ToggleLook()
    for i = 61, 120 do G.t = i / 60; G.hooks.CalcView(G.ply, V(), {}, 75) end
    assert(G.mod.S.look, "look mode on")
    anim = "knock"
    G.t = G.t + 1 / 30; G.hooks.CalcView(G.ply, V(), {}, 75)
    assert(G.mod.S.look == nil, "a knockdown leaves look mode (EXE 0x8006726C)")
    -- entering look mode again while still knocked down does not get thrown out (only the entry counts)
    G.mod.ToggleLook()
    G.t = G.t + 1 / 30; G.hooks.CalcView(G.ply, V(), {}, 75)
    assert(G.mod.S.look, "no new contact: stays")
    SpikeGmod.Movement = nil
  end)
end

function T.test_glue_camera_relative_movement()
  withGlue(function(G)
    for i = 1, 100 do G.t = i / 60; G.hooks.CalcView(G.ply, V(), {}, 75) end
    local cmd = fakeCmd(10000, 0)
    G.hooks.CreateMove(cmd)
    near(cmd.ang.p, 0, 1e-9, "pitch 0: forward stays on the ground")
    near(cmd.ang.y, 90, 0.5, "forward = away from the camera")
  end)
end

function T.test_glue_look_mode_toggle()
  withGlue(function(G)
    for i = 1, 100 do G.t = i / 60; G.hooks.CalcView(G.ply, V(), {}, 75) end
    G.cmds.spike_cam_look()
    local view
    for i = 101, 160 do G.t = i / 60; view = G.hooks.CalcView(G.ply, V(), {}, 75) end
    assert(view.drawviewer == false, "Spike hidden in look mode")
    near(view.origin.z, 50, 0.5, "eye 200/4 above the feet")
    near(view.origin.x, 0, 0.5); near(view.origin.y, 0, 0.5)
    assert(G.hooks.ShouldDrawLocalPlayer(G.ply) == false)
    local cmd = fakeCmd(10000, 0)
    G.hooks.CreateMove(cmd)
    assert(cmd.cleared and cmd.f == 0, "Spike frozen in look mode")
    assert(cmd.removed > 0, "jump/attack keys removed")
    G.cmds.spike_cam_look()
    for i = 161, 220 do G.t = i / 60; view = G.hooks.CalcView(G.ply, V(), {}, 75) end
    assert(view.drawviewer == true, "back to third person")
    near(view.origin.z, 124.5, 1, "back at the follow camera")
  end)
end

function T.test_glue_blend_takes_about_15_ticks()
  withGlue(function(G)
    for i = 1, 100 do G.t = i / 30; G.hooks.CalcView(G.ply, V(), {}, 75) end
    G.cmds.spike_cam_look()
    local zs = {}
    for i = 101, 120 do G.t = i / 30; zs[#zs + 1] = G.hooks.CalcView(G.ply, V(), {}, 75).origin.z end
    assert(zs[1] > 100, "starts at the old view: " .. zs[1])
    near(zs[16], 50, 0.01, "done after the blend")
    assert(zs[8] > 50.5, "still blending after 8 ticks")
  end)
end

function T.test_glue_keys_and_non_spike()
  withGlue(function(G)
    for i = 1, 60 do G.t = i / 30; G.hooks.CalcView(G.ply, V(), {}, 75) end
    local before = G.mod.Debug().yaw
    G.keys[#"RIGHTARROW"] = true                       -- the stub key code is the name's length
    for i = 61, 70 do G.t = i / 30; G.hooks.CalcView(G.ply, V(), {}, 75) end
    G.keys[#"RIGHTARROW"] = nil
    eq((G.mod.Debug().yaw - before) % 4096, 340, "10 ticks of D-pad right")
    G.ply.GetMoveType = function() return MOVETYPE_NOCLIP end
    eq(G.hooks.CalcView(G.ply, V(), {}, 75), nil, "noclip: GMod's own view")
    G.ply.GetMoveType = function() return MOVETYPE_WALK end
    G.ply.spike = false
    eq(G.hooks.CalcView(G.ply, V(), {}, 75), nil, "non-Spike: GMod's own view")
    eq(G.hooks.ShouldDrawLocalPlayer(G.ply), nil)
    eq(G.hooks.PreDrawViewModel(nil, G.ply), nil)
  end)
end

-- helper/controls: vanilla L1 / L2 / jump / D-pad rules in the glue (core/controls.lua, EXE camera rig 0x80048454)
function T.test_glue_l2_only_from_allowed_states()
  withGlue(function(G)
    local anim = "run"
    SpikeGmod.Movement = {State = function() return {anim = anim, class = 3} end, FacingYaw = function() return 90 end}
    G.ply.wep = {GetClass = function() return "spike_club" end}
    for i = 1, 60 do G.t = i / 30; G.hooks.CalcView(G.ply, V(), {}, 75) end
    eq(G.mod.Shoulder("L2"), "deny", "club + running: refused")
    assert(G.mod.S.look == nil)
    anim = "idle"
    eq(G.mod.Shoulder("L2"), "look")
    eq(G.mod.LookMode(), "look")
    eq(G.mod.Shoulder("L1"), "exit", "L1 leaves the plain look")
    assert(G.mod.S.look == nil)
    G.ply.wep = {GetClass = function() return "spike_slingback" end}
    anim = "walk"
    eq(G.mod.Shoulder("L2"), nil, "slingback while walking: silently nothing")
    anim = "run"
    eq(G.mod.Shoulder("L2"), "target")
    eq(G.mod.Shoulder("L1"), "exit", "L1 leaves targeting")
    SpikeGmod.Movement = nil
  end)
end

function T.test_glue_jump_leaves_plain_look_only()
  withGlue(function(G)
    for i = 1, 60 do G.t = i / 30; G.hooks.CalcView(G.ply, V(), {}, 75) end
    G.mod.Shoulder("L2")
    for i = 61, 70 do G.t = i / 30; G.hooks.CalcView(G.ply, V(), {}, 75) end
    local cmd = fakeCmd(0, 0)
    cmd.down = true
    G.hooks.CreateMove(cmd)
    assert(G.mod.S.look == nil, "R1 in plain look: look mode left")
    assert(cmd.added and not cmd.cleared, "the jump goes through")
    -- targeting: no jump, stays
    G.ply.wep = {GetClass = function() return "spike_slingback" end}
    SpikeGmod.Input = {HoldingSling = function(p) return p.wep ~= nil and p.wep:GetClass() == "spike_slingback" end}
    G.mod.Shoulder("L2")
    for i = 71, 80 do G.t = i / 30; G.hooks.CalcView(G.ply, V(), {}, 75) end
    local c2 = fakeCmd(0, 0)
    c2.down = false
    G.hooks.CreateMove(c2)
    c2.down = true
    G.hooks.CreateMove(c2)
    eq(G.mod.LookMode(), "target", "targeting ignores R1")
    assert(c2.cleared)
    SpikeGmod.Input = nil
  end)
end

function T.test_glue_look_dpad_and_crouch_eye()
  withGlue(function(G)
    local class = 1
    SpikeGmod.Movement = {State = function() return {anim = "idle", class = class} end, FacingYaw = function() return 90 end}
    for i = 1, 60 do G.t = i / 30; G.hooks.CalcView(G.ply, V(), {}, 75) end
    G.mod.Shoulder("L2")
    local y0 = G.mod.S.look.yaw
    G.keys[#"RIGHTARROW"] = true
    for i = 61, 70 do G.t = i / 30; G.hooks.CalcView(G.ply, V(), {}, 75) end
    G.keys[#"RIGHTARROW"] = nil
    eq((y0 - G.mod.S.look.yaw) % 4096, 10 * 0x18, "D-pad right in look: 0x18 per tick")
    class = 8
    local view
    for i = 71, 120 do G.t = i / 30; view = G.hooks.CalcView(G.ply, V(), {}, 75) end
    near(view.origin.z, 30, 0.5, "crouched look eye 120/4")
    SpikeGmod.Movement = nil
  end)
end

function T.test_glue_recenter_gate()
  withGlue(function(G)
    for i = 1, 60 do G.t = i / 30; G.hooks.CalcView(G.ply, V(), {}, 75) end
    eq(G.mod.Shoulder("L1"), "recenter")
    G.mod.S.rig.l1 = 20                                  -- 4 ticks into a recenter
    eq(G.mod.Shoulder("L1"), nil, "L1 within the first 9 ticks of a recenter does nothing")
    eq(G.mod.S.rig.l1, 20, "the rig is not restarted (countdown >= 15)")
  end)
end

-- helper/radar: the Monkey Radar L2 close-up (camera.lua radar block, core/radar.lua).
function T.test_glue_radar_closeup()
  withGlue(function(G)
    SpikeGmod.Radar = dofile("addon/spikegmod/lua/spikegmod/core/radar.lua")
    local played = {}
    SpikeGmod.SoundEvents = {Play = function(n) played[#played + 1] = n end}
    local wep = {GetClass = function() return "spike_radar" end}
    function G.ply:GetActiveWeapon() return wep end
    local mon = {pos = V(500, 0, 0), caught = false}
    function mon:GetPos() return self.pos end
    function mon:GetVelocity() return V(0, 0, 0) end
    function mon:GetAngles() return {p = 0, y = 0, r = 0} end            -- faces +x
    function mon:GetCaught() return self.caught end
    function mon:EntIndex() return 77 end
    local target = nil
    function G.ply:GetNWEntity() return target end
    for i = 1, 60 do G.t = i / 30; G.hooks.CalcView(G.ply, V(), {}, 75) end
    G.cmds.spike_cam_look()                                    -- radar held, nothing remembered: nothing at all
    assert(#played == 0 and not G.mod.RadarCloseup() and not G.mod.Debug().look)
    target = mon
    G.cmds.spike_cam_look()
    assert(G.mod.RadarCloseup() and played[1] == "cam_look_on" and G.mod.RadarFlashStart() == G.t)
    local view
    local xs = {}
    for i = 61, 160 do G.t = i / 30; view = G.hooks.CalcView(G.ply, V(), {}, 75); xs[#xs + 1] = view.origin.x end
    -- in front of the monkey (+x): snapped at dist 1120 PSX (280 u) on the first tick, then the follow rig's rest
    near(xs[1], 500 + 1120 / 4, 1, "snapped in front of the monkey")
    assert(view.origin.x > 690 and view.origin.x < 780, "stays in front of the monkey: " .. view.origin.x)
    near(view.origin.y, 0, 1)
    assert(math.abs(view.angles.y) > 170, "looking back at the monkey: " .. view.angles.y)
    assert(G.mod.Debug().radar and G.mod.Debug().radarTarget == 77)
    local cmd = fakeCmd(10000, 0)
    G.hooks.CreateMove(cmd)
    assert(cmd.cleared and cmd.f == 0 and cmd.removed > 0, "Spike does not walk or jump in the close-up")
    -- L2 again: off, sound 5
    G.cmds.spike_cam_look()
    assert(not G.mod.RadarCloseup() and played[2] == "cam_look_off")
    for i = 71, 80 do G.t = i / 30; view = G.hooks.CalcView(G.ply, V(), {}, 75) end
    near(view.origin.z, 124.5, 1, "back at the follow camera")
    -- monkey caught while watching: silent exit
    G.cmds.spike_cam_look()
    assert(G.mod.RadarCloseup())
    mon.caught = true
    G.t = G.t + 1 / 30; G.hooks.CalcView(G.ply, V(), {}, 75)
    assert(not G.mod.RadarCloseup() and #played == 3)
    SpikeGmod.Radar, SpikeGmod.SoundEvents = nil, nil
  end)
end

-- helper/death: a dead Spike keeps the vanilla camera, following his corpse (no GMod death view); the rig is not
-- re-initialised at the death (no jump) and is re-initialised at the respawn.
function T.test_glue_dead_spike_keeps_vanilla_camera_on_corpse()
  withGlue(function(G)
    local alive = true
    function G.ply:Alive() return alive end
    local corpse = {pos = V(0, 0, 0), yaw = 90}
    function corpse:GetPos() return self.pos end
    function corpse:GetAngles() return {p = 0, y = self.yaw, r = 0} end
    local managed = true
    SpikeGmod.Death = {Managed = function() return managed end, Corpse = function() return corpse end}
    local view
    for i = 1, 200 do G.t = i / 60; view = G.hooks.CalcView(G.ply, V(), {}, 75) end
    local rig = G.mod.S.rig
    alive = false
    for i = 201, 260 do G.t = i / 60; view = G.hooks.CalcView(G.ply, V(), {}, 75) end
    assert(view, "dead: still Spike's camera (not GMod's death view)")
    assert(G.mod.S.rig == rig, "no re-init at the death")
    near(view.origin.y, -211.5, 4, "still behind the corpse")
    near(view.origin.z, 124.5, 1, "rest height")
    eq(G.mod.Debug().class, 14, "class 0xE (dead)")
    -- the dead player's own position is ignored: the corpse is the subject
    G.ply.pos = V(5000, 0, 0)
    for i = 261, 300 do G.t = i / 60; view = G.hooks.CalcView(G.ply, V(), {}, 75) end
    near(view.origin.x, 0, 1, "follows the corpse, not the dead player")
    -- the stick reaches only the camera: CreateMove leaves the dead player's command alone
    local cmd = fakeCmd(10000, 0)
    G.hooks.CreateMove(cmd)
    eq(cmd.ang, nil, "no view angles set while dead")
    -- spike_death_anim 0: GMod's own death view
    managed = false
    eq(G.hooks.CalcView(G.ply, V(), {}, 75), nil, "not managed: GMod's view")
    managed = true
    -- respawn far away: the rig re-inits behind the new spot
    alive = true
    G.ply.pos = V(1000, 1000, 0)
    for i = 301, 310 do G.t = i / 60; view = G.hooks.CalcView(G.ply, V(), {}, 75) end
    assert(G.mod.S.rig ~= rig, "re-init at the respawn")
    near(view.origin.x, 1000, 30, "camera at the new spot")
    SpikeGmod.Death = nil
  end)
end

function T.test_club_spin_keeps_the_camera_still()
  -- [s12] MEASURED (helper/capture, research copy, Stun Club spun in place for ~4 s, left stick idle): the rig yaw stays
  -- 3072 every spin tick while the behind yaw follows the spinning facing; the still counter is zeroed each tick
  -- (EXE 0x80048EF8, pad word 0x800E54A0 != 0), so the 18-tick recenter never starts. Released: it counts again.
  local function run(spin)
    local st = rest()
    local yaws = {}
    for k = 1, 130 do
      local a = k * 341 * 2 * math.pi / 4096                -- 30 deg a tick (core/swing.lua SPIN_RATE)
      C.step(st, inp({face = {x = math.floor(4096 * math.sin(a)), z = math.floor(4096 * math.cos(a))}, spin = spin}))
      yaws[k] = st.yaw
    end
    return st, yaws
  end
  local st, yaws = run(true)
  for k = 1, 130 do eq(yaws[k], 3072, "yaw on spin tick " .. k) end
  eq(st.still, 0, "still counter zeroed while spinning")
  local _, free = run(false)
  local moved = false
  for k = 1, 130 do moved = moved or free[k] ~= 3072 end
  assert(moved, "without the spin flag the recenter chases the facing (the old port bug)")
end

-- [helper/victorycam] the victory cameras on the winner's own view (camera.lua VictoryTick, core/capture.lua).
function T.test_glue_victory_camera_own_view_cut_and_back()
  withGlue(function(G)
    SpikeGmod.CaptureCore = dofile("addon/spikegmod/lua/spikegmod/core/capture.lua")
    local start, alive = 0, true
    SpikeGmod.Victory = {Start0 = function() return start end,
      Phase = function() if start > 0 and alive then return {} end end,
      Tick = function() if start > 0 then return math.floor((G.t - start) * 30 + 1e-6) end end}
    local view
    local function run(a, b) for i = a, b do G.t = i / 60; view = G.hooks.CalcView(G.ply, V(), {}, 75) end end
    run(1, 200)
    local follow = view.origin
    near(follow.y, -211.5, 4, "follow view behind Spike (he faces +y)")
    start = G.t + 1e-4
    run(201, 201 + 2 * 15)                                     -- v ~15: last_monkey_get moves in toward Spike
    assert(G.mod.VictoryCam(), "running")
    assert(view.origin.y > follow.y + 60, "moved in: " .. view.origin.y)
    run(232, 201 + 2 * 21)                                     -- v 20: the cut in front of Spike (+y)
    assert(view.origin.y > 40 and view.origin.y < 90, "in front of Spike: " .. view.origin.y)
    run(244, 201 + 2 * 40)                                     -- pulled back ~664 PSX = ~166 u
    assert(view.origin.y > 200 and view.origin.y < 225, "pulled back: " .. view.origin.y)
    local z40 = view.origin.z
    run(282, 201 + 2 * 100)                                    -- the climb from v 64: 6 PSX a tick
    assert(view.origin.z > z40 + 40, "climbing: " .. view.origin.z)
    G.cmds.spike_cam_look()
    run(402, 404)
    assert(G.mod.S.look == nil, "no look view while it runs")
    start = 0                                                  -- the victory ends (respawn): back to the follow view
    run(405, 410)
    assert(not G.mod.VictoryCam())
    assert(view.origin.y < -150, "follow view again: " .. view.origin.y)
    -- switched off: a new victory leaves the view alone
    G.cv.spike_capture_cam.v = "0"
    start = G.t + 1e-4
    run(411, 460)
    assert(not G.mod.VictoryCam() and view.origin.y < -150, "off: follow view")
    G.cv.spike_capture_cam.v = "1"
    run(461, 470)
    assert(not G.mod.VictoryCam(), "a victory declined at its start stays off")
    SpikeGmod.Victory, SpikeGmod.CaptureCore = nil, nil
  end)
end

-- [s12] user: the victory zoom-in looked choppy. The rig steps on the victory clock (CurTime), the frame blend ran on the
-- camera's own tick clock: out of phase, some frames held and some jumped two steps. Now it blends on the victory clock.
function T.test_glue_victory_camera_zoom_is_smooth_out_of_phase()
  withGlue(function(G)
    SpikeGmod.CaptureCore = dofile("addon/spikegmod/lua/spikegmod/core/capture.lua")
    local start = 0
    SpikeGmod.Victory = {Start0 = function() return start end,
      Phase = function() if start > 0 then return {} end end,
      Tick = function() if start > 0 then return math.floor((G.t - start) * 30 + 1e-6) end end}
    local F = 144
    for i = 1, 3 * F do G.t = i / F; G.hooks.CalcView(G.ply, V(), {}, 75) end
    start = G.t + 0.5 / 30 + 0.003                           -- half a tick out of the camera's phase
    local ys = {}
    for i = 3 * F + 1, 3 * F + math.floor(0.62 * F) do
      G.t = i / F
      local v = G.hooks.CalcView(G.ply, V(), {}, 75)
      if G.t > start + 3 / 30 and G.t < start + 18 / 30 then ys[#ys + 1] = v.origin.y end
    end
    local lo, hi = math.huge, 0
    for i = 2, #ys do local d = ys[i] - ys[i - 1]; lo = math.min(lo, d); hi = math.max(hi, d) end
    -- vanilla's move speeds up in steps (op 18; MEASURED in GMod s12: +40..80 % every 3 ticks, seen as hitches at
    -- 144 fps): the 3-tick path average makes each frame's step grow at most a little on the last one, never a held
    -- frame (0) or a doubled one (the old out-of-phase blend: 0.47 .. 2.4 within the same ticks)
    assert(#ys > 60, "frames sampled")
    for k = 3, #ys do
      local d0, d1 = ys[k - 1] - ys[k - 2], ys[k] - ys[k - 1]
      assert(d1 > 0 and d1 >= d0 - 0.01 and d1 <= d0 + 0.07, string.format("frame %d: step %.3f after %.3f", k, d1, d0))
    end
    SpikeGmod.Victory, SpikeGmod.CaptureCore = nil, nil
  end)
end

return T
