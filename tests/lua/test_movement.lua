-- Vanilla movement model (core/movement.lua) against the game's code and the research-copy measurements
-- (research/NOTES.md "Movement (vanilla)"). Units: PSX units per tick unless said.
local Mv = dofile("addon/spikegmod/lua/spikegmod/core/movement.lua")

local function eq(a, b, msg) if a ~= b then error((msg or "") .. " expected " .. tostring(b) .. " got " .. tostring(a), 2) end end
local function near(a, b, tol, msg)
  if math.abs(a - b) > tol then error((msg or "") .. " expected " .. tostring(b) .. " +- " .. tol .. " got " .. tostring(a), 2) end
end

-- stick straight "forward" in world +x (yaw 0) with strength m
local function stick(m, yaw)
  yaw = yaw or 0
  local r = math.rad(yaw)
  return {dx = m > 0 and math.cos(r) or 0, dy = m > 0 and math.sin(r) or 0, m = m, class = Mv.stickClass(m)}
end
local function speed(s) local x, _, z = Mv.stepInts(s) return math.sqrt(x * x + z * z) end

local T = {}

function T.stick_dead_zone_and_full()
  eq(Mv.stickM(0, 0), 0)
  eq(Mv.stickM(53, 0), 0, "radius 53 still dead")       -- controls study: dead zone ~52/127
  eq(Mv.stickM(54, 0), 1)
  eq(Mv.stickM(0, 127), 125, "full axis")
  eq(Mv.stickM(127, 127), 127, "full diagonal")
  eq(Mv.stickM(-128, 0), 127)
  eq(Mv.stickClass(70), 2); eq(Mv.stickClass(71), 4); eq(Mv.stickClass(124), 4); eq(Mv.stickClass(125), 8)
end

function T.cmd_roundtrip_for_input_helper()
  for _, xy in ipairs({{0, 127}, {-128, 0}, {60, -40}, {127, 127}}) do
    local f, s = Mv.cmdFromStick(xy[1], xy[2])
    local x, y = Mv.rawFromCmd(f, s)
    eq(x, xy[1]); eq(y, xy[2])
  end
  -- GMod keyboard full move (cl_forwardspeed 10000) reads as a full stick
  local x, y = Mv.rawFromCmd(10000, 0)
  eq(Mv.stickM(x, y), 125)
end

-- EXE: walk/jog = face * m / 8 (type 3), run = ((face * m) >> 7) * RUNSP >> 5 (type 4), whole units per tick.
-- MEASURED (controls study, +-10 %, camera turning): m 10 -> 1.0, 22 -> 2.1, 37 -> 4.2, 53 -> 6.0, 71 -> 7.6,
-- 92 -> 11.6, 113 -> 13.4; straight run (walkfwd.json, m 125) 30 every tick; toward.json (m 127) 31.
function T.gait_speeds_exe_and_measured()
  local exe = {[10] = 1, [22] = 2, [37] = 4, [53] = 6, [71] = 8, [92] = 11, [113] = 14, [125] = 30, [127] = 31}
  for m, v in pairs(exe) do eq(Mv.groundSpeed(m), v, "m " .. m) end
  local measured = {[10] = 1.0, [22] = 2.1, [37] = 4.2, [53] = 6.0, [71] = 7.6, [92] = 11.6, [113] = 13.4}
  for m, v in pairs(measured) do near(Mv.groundSpeed(m), v, math.max(1.0, v * 0.12), "measured m " .. m) end
  -- GMod units/s: full run 225 (m 125) / 232.5 (m 127)
  eq(Mv.groundSpeed(125) * Mv.UPS_PER_PSX_TICK, 225)
end

-- Run steady state: every tick moves exactly 30 (walkfwd.json: pos deltas 30, 30, 30 ...).
function T.run_from_rest_accel_then_steady()
  local s = Mv.new(0)
  local got = {}
  for i = 1, 10 do
    Mv.tick(s, {stick = stick(125), grounded = true})
    got[i] = Mv.stepInts(s)
  end
  eq(s.anim, "run")
  -- limiter: first tick 12 (+0xEE set, 49152), clamped -> +0xEE clear. helper/moves2: with +0xEE clear the ground code
  -- (EXE 0x800626EC -> 0x80062734) runs limiter(slow) on the target first, so the main slow limiter (0x80062908)
  -- reaches that limited target and sets +0xEE again: 12, 16, 28 (fast), 30. walkfwd.json MEASURED 12, 28, 30.
  local want = {12, 16, 28, 30, 30, 30, 30, 30, 30, 30}
  for i = 1, 10 do eq(got[i], want[i], "tick " .. i) end
end

-- Releasing the stick at full run: 12 off at once, then 4 per tick. toward.json release: 22 -> 14 -> 10 -> 6 -> 0.
function T.stop_decel()
  local s = Mv.new(0)
  for _ = 1, 12 do Mv.tick(s, {stick = stick(127), grounded = true}) end
  eq(Mv.stepInts(s), 31)
  local got = {}
  for i = 1, 7 do Mv.tick(s, {stick = stick(0), grounded = true}); got[i] = Mv.stepInts(s) end
  eq(s.anim, "idle")
  -- helper/moves2 (EXE 0x80062734, see run_from_rest): fast 12, slow 4 (sets +0xEE), fast 12, then the rest
  local want = {19, 15, 3, 0, 0, 0, 0}
  for i = 1, 7 do eq(got[i], want[i], "tick " .. i) end
end

-- Turning: 0x155 per tick toward the stick (29.98 deg), snaps when within one step. toward.json: facing 0, -30,
-- -60, ... -180 one step per tick (6 steps = 179.9, so the 7th snaps).
function T.turn_rate()
  local s = Mv.new(0)
  local faces = {}
  for i = 1, 7 do Mv.tick(s, {stick = stick(127, 180), grounded = true}); faces[i] = s.face end
  near(math.abs((faces[1] + 180) % 360 - 180), 29.98, 0.01)
  near(math.abs((faces[5] + 180) % 360 - 180), 149.9, 0.05)
  near(faces[6] % 360, 180, 0.2, "six steps = 179.9 deg")
  near(faces[7] % 360, 180, 0.001, "snapped on the 7th")
end

-- Walk/jog only move while the stick is in front of the facing (pad +0x1B0 > 0): reversing turns on the spot.
function T.walk_turns_on_the_spot()
  local s = Mv.new(0)
  local moved = {}
  for i = 1, 6 do Mv.tick(s, {stick = stick(40, 180), grounded = true}); moved[i] = speed(s) end
  eq(s.anim, "walk")
  for i = 1, 4 do eq(moved[i], 0, "tick " .. i) end
  assert(moved[5] > 0, "moves once the stick is within 90 deg of the old facing")
end

-- Run has no such check: it arcs round (keeps moving while turning).
function T.run_reversal_arcs()
  local s = Mv.new(0)
  for _ = 1, 10 do Mv.tick(s, {stick = stick(127, 0), grounded = true}) end
  Mv.tick(s, {stick = stick(127, 180), grounded = true})
  assert(speed(s) > 10, "still moving on the first reversed tick")
end

local function jump(held, pressDj)
  local s = Mv.new(0)
  Mv.tick(s, {stick = stick(0), grounded = true})
  s.jumpPending = true
  local y, top, vys = 0, 0, {}
  for i = 1, 60 do
    local grounded = (i == 1) or y >= 0         -- engine ground state before this tick's move
    if pressDj and i == pressDj then s.jumpPending = true end
    Mv.tick(s, {stick = stick(0), grounded = grounded, jumpHeld = held and i <= 6})
    local _, iy = Mv.stepInts(s)
    vys[i] = iy
    y = y + iy
    if y < top then top = y end
    if i > 2 and y >= 0 then break end
  end
  return -top, vys, s
end

-- EXE: take-off vy = (GRAVT + JUMP1) << 7 = -46.16/tick, gravity GRAVT << 7 = 5.406/tick^2, JUMP2 added at the
-- end of jump_start (3 ticks) if the button is still held. MEASURED (toward.json, R1 held 6 ticks): rise 382,
-- vy -46, (-40), -35, (-50), -45, ...
function T.jump_held_matches_measured()
  local h, vys = jump(true)
  eq(h, 382)
  local want = {-46, -40, -35, -50, -45, -40, -34}
  for i = 1, #want do eq(vys[i], want[i], "tick " .. i) end
end

function T.jump_tap_is_lower()
  local h = jump(false)
  eq(h, 216)            -- EXE model; not yet measured in the game
end

-- Double jump: cond 0x26 needs |vy| < 38 (0x800656DC); vy = JUMP3 << 7 = -52.5/tick.
function T.double_jump_only_near_the_top()
  local _, _, s = jump(true, 2)                    -- vy -40 at that tick: refused
  assert(s.anim ~= "djump" and s.anim ~= "djump_start" and s.anim ~= "djump_land", "no double jump at vy -40")
  local h2 = jump(true, 9)                         -- vy about -29 by then: allowed
  assert(h2 > 382 + 150, "double jump adds height, got " .. h2)
end

-- Walking off a ledge: keeps walking until falling >= 17/tick (cond 0x18), then anim 36 (motion 1: x4000/4096).
function T.ledge_fall()
  local s = Mv.new(0)
  for _ = 1, 10 do Mv.tick(s, {stick = stick(127), grounded = true}) end
  local ticks = 0
  repeat Mv.tick(s, {stick = stick(127), grounded = false}); ticks = ticks + 1 until s.anim == "fall" or ticks > 10
  eq(s.anim, "fall")
  eq(ticks, 4)                                    -- 5.4, 10.8, 16.2, 21.6 -> falls on the 4th
  local v0 = s.vx
  Mv.tick(s, {stick = stick(127), grounded = false})
  near(s.vx, v0 * 4000 / 4096, 2)
end

-- Gadget swing: motion 6 stops Spike at 4 per tick (+0xEE cleared). MEASURED: club swing stops a run, 27 -> 0
-- during club:5 (8 ticks).
function T.swing_stops_a_run()
  local s = Mv.new(0)
  for _ = 1, 12 do Mv.tick(s, {stick = stick(125), grounded = true}) end
  local n = 0
  while speed(s) > 0 and n < 20 do Mv.tick(s, {stick = stick(125), grounded = true, swing = true, aimYaw = 0}); n = n + 1 end
  assert(n <= 8, "stopped within club:5 (8 ticks), took " .. n)
end

-- Air: type 7 = stick direction, run speed; no turning in jump anims.
function T.air_control_follows_stick()
  local s = Mv.new(0)
  Mv.tick(s, {stick = stick(0), grounded = true})
  s.jumpPending = true
  Mv.tick(s, {stick = stick(0), grounded = true})
  for _ = 1, 8 do Mv.tick(s, {stick = stick(127, 90), grounded = false}) end
  local x, _, z = Mv.stepInts(s)
  eq(x, 0); assert(z > 20, "moving along the stick, got " .. z)
  near(s.face, 0, 0.001, "facing unchanged in the air")
end

function T.keyboard_modes()
  eq(Mv.keyboardM(0, false, false, 40, 100, 125), nil)
  eq(Mv.keyboardM(0, true, false, 40, 100, 125), 40)
  eq(Mv.keyboardM(1, true, false, 40, 100, 125), 100)
  eq(Mv.keyboardM(2, false, false, 40, 100, 125), 100)
  eq(Mv.keyboardM(2, false, true, 40, 100, 125), nil)
  eq(Mv.keyboardM(2, true, false, 40, 100, 125), 40)
  local st = Mv.stickInput(10000, 0, 90, {fwd = 1, side = 0}, {mode = 0, walk = true, walkM = 40, jogM = 100})
  eq(st.m, 40); eq(st.class, 2); near(st.dy, 1, 1e-9); near(st.dx, 0, 1e-9)
  local st2 = Mv.stickInput(0, 10000, 0, {fwd = 0, side = 1}, {mode = 0})
  eq(st2.m, 125); near(st2.dy, -1, 1e-9, "right of yaw 0 is -y")
end

function T.unfriction_restores_speed()
  for _, sp in ipairs({15, 60, 90, 225}) do
    local pre = Mv.unfriction(sp, 8, 100, 1 / 66)
    local drop = math.max(pre, 100) * 8 / 66
    near(pre - drop, sp, 1e-6, "speed " .. sp)
  end
end

function T.anim_rate_walk_scales_with_m()
  near(Mv.gaitRate("walk", 64), 0.5, 1e-9)
  near(Mv.gaitRate("jog", 128), 1, 1e-9)
  eq(Mv.gaitRate("run", 125), 1)
end

-- ONE facing during a swing: the swing machine's facing (core/swing.lua: latched push aim at 30 deg/tick, spins)
-- is copied as Spike's facing; the stop is still the core's (4/tick).
function T.swing_facing_is_the_swing_machines()
  local Sw = dofile("addon/spikegmod/lua/spikegmod/core/swing.lua")
  local s = Mv.new(0)
  for _ = 1, 12 do Mv.tick(s, {stick = stick(125), grounded = true}) end
  local sw = Sw.new("club", s.face)
  local pushed = false
  for i = 1, 14 do
    Sw.step(sw, {push = not pushed, pushAim = -90, held = false, look = -90})
    pushed = true
    Mv.tick(s, {stick = stick(125), grounded = true, swing = sw.phase ~= "idle", aimYaw = 45,
                swingFacing = sw.phase ~= "idle" and sw.facing or nil})
    if sw.phase ~= "idle" then near((s.face - sw.facing + 540) % 360 - 180, 0, 1e-9, "tick " .. i) end
  end
  near((s.face + 90 + 540) % 360 - 180, 0, 1e-9, "turned to the push aim (-90), not the camera (45)")
  eq(speed(s), 0, "stopped")
end

-- Pad path (spikegmod/input.lua): raw stick -> usercmd, nil inside the vanilla dead zone.
function T.pad_cmd()
  eq(Mv.padCmd(0, 53), nil)
  local f, sd = Mv.padCmd(0, 127)
  local x, y = Mv.rawFromCmd(f, sd)
  eq(x, 0); eq(y, 127)
  -- the gesture engine's magnitude (right stick) and the movement core's (left stick) are the same EXE routine
  local G = dofile("addon/spikegmod/lua/spikegmod/core/gesture.lua")
  for _, xy in ipairs({{0, 0}, {54, 0}, {60, -40}, {-100, 30}, {127, 127}, {-128, -128}}) do
    eq(G.mag(xy[1], xy[2]), Mv.stickM(xy[1], xy[2]), xy[1] .. "," .. xy[2])
  end
end

-- Crawl (crouch held, motion type 2, EXE): (face/2 * m) >> 2 = m/8 per tick; turn type 1 = 0x71 per tick.
-- tb_run6: the bot crawled with forward 60 (stick m 0) -> speed 0; with m 40 it must move 5/tick (37.5 u/s).
function T.crawl_moves_at_the_vanilla_crawl_speed()
  local s = Mv.new(0)
  Mv.tick(s, {stick = stick(0), grounded = true, crouch = true})
  eq(s.anim, "crawl")
  for _ = 1, 10 do Mv.tick(s, {stick = stick(40), grounded = true, crouch = true}) end
  eq(s.anim, "crawl"); eq(speed(s), 5)
  eq(speed(s) * Mv.UPS_PER_PSX_TICK, 37.5)
  local f, sd = Mv.cmdFromStick(0, 84)                       -- the test plan's cmd_for_m(40) = raw r 84
  eq(Mv.stickInput(f, sd, 0, nil).m, 40)
  -- turning while crawling: 0x71 = 9.93 deg/tick
  Mv.tick(s, {stick = stick(40, 90), grounded = true, crouch = true})
  near(s.face, 0x71 * 360 / 4096, 1e-9)
end

-- Fall damage (EXE 0x80066770 landing handler; counter +0xFC at 0x800633D0): a landing hurts only after 6 ticks in a
-- row at the falling cap 128 PSX/tick. From rest the cap is reached on tick 24, so the smallest hurting drop is
-- 2122 PSX (530.5 GMod units); 2121 is safe.
function T.fall_counter_counts_ticks_at_the_cap()
  local s = Mv.new(0); s.anim = "fall"
  for i = 1, 23 do Mv.tick(s, {grounded = false}); eq(s.fallCap, 0, "tick " .. i) end
  for i = 1, 8 do Mv.tick(s, {grounded = false}); eq(s.fallCap, i, "cap tick " .. i) end
  assert(Mv.hardLanding(s))
  Mv.tick(s, {grounded = true}); Mv.tick(s, {grounded = true})
  eq(s.fallCap, 0, "landing resets")
  assert(not Mv.hardLanding(s))
end

function T.hurt_drop_height()
  local hurt, safe = Mv.hurtDropHeight()
  eq(hurt, 2122); eq(safe, 2121)
end

function T.double_jump_on_flat_ground_never_hurts()
  local s = Mv.new(0)
  Mv.tick(s, {stick = stick(0), grounded = true})
  s.jumpPending = true
  local y, maxCap, dj = 0, 0, false
  for i = 1, 120 do
    local grounded = (i == 1) or y >= 0
    if i == 9 then s.jumpPending = true end
    Mv.tick(s, {stick = stick(0), grounded = grounded, jumpHeld = i <= 6})
    if s.anim == "djump_start" then dj = true end
    local _, iy = Mv.stepInts(s)
    y = y + iy
    if (s.fallCap or 0) > maxCap then maxCap = s.fallCap end
    if i > 2 and y >= 0 then break end
  end
  assert(dj, "double jumped")
  eq(maxCap, 0, "never at the falling cap")
  assert(not Mv.hardLanding(s))
end

-- helper/controls: vanilla L3 crouch rows (0:11, 2:50, 17:-12, 17:-11, 19:12, 17/19:26 -> 68)
function T.crouch_needs_the_stick_centred_and_crawl_keeps_going()
  local s = Mv.new(0)
  for _ = 1, 3 do Mv.tick(s, {stick = stick(100), grounded = true}) end
  eq(s.anim, "jog")
  Mv.tick(s, {stick = stick(100), grounded = true, crouch = true})
  assert(s.anim ~= "crawl", "no crouch with the stick out: " .. s.anim)
  Mv.tick(s, {stick = stick(0), grounded = true, crouch = true})       -- jog -> idle (row 3:12)
  Mv.tick(s, {stick = stick(0), grounded = true, crouch = true})       -- idle + L3 -> crouch (row 0:11)
  eq(s.anim, "crawl")
  for _ = 1, 5 do Mv.tick(s, {stick = stick(40), grounded = true, crouch = false}) end
  eq(s.anim, "crawl", "crawling without L3 held")
  Mv.tick(s, {stick = stick(0), grounded = true, crouch = false})
  eq(s.anim, "idle", "stick centred and L3 up: stand")
end

function T.jump_in_crouch_stands_up_without_jumping()
  local s = Mv.new(0)
  Mv.tick(s, {stick = stick(0), grounded = true, crouch = true})
  eq(s.anim, "crawl")
  s.jumpPending = true
  Mv.tick(s, {stick = stick(0), grounded = true, crouch = true, jumpHeld = true})
  eq(s.anim, "crouch_up", "row 17 cond 26 -> 68 (helper/react)")
  assert(s.vy == 0, "no jump velocity")
  local k = 1
  while s.anim == "crouch_up" and k < 50 do Mv.tick(s, {stick = stick(0), grounded = true}); k = k + 1 end
  eq(k, 17, "68: 16 frames"); eq(s.anim, "idle")
end

return T
