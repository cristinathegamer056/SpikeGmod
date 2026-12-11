-- RC Car rules (core/rccar.lua, helper/rccar). docs/rccar.md.
local R = dofile("addon/spikegmod/lua/spikegmod/core/rccar.lua")

local function eq(a, b, msg) if a ~= b then error((msg or "") .. " expected " .. tostring(b) .. " got " .. tostring(a), 2) end end
local function near(a, b, tol, msg) if math.abs(a - b) > (tol or 1e-6) then error((msg or "") .. " expected " .. tostring(b) .. " got " .. tostring(a), 2) end end
local function has(t, v) for _, x in ipairs(t) do if x == v then return true end end return false end
local T = {}

local UP = {x = 0, y = 0, z = 1}
local function drive(t) t.held = t.held ~= false; t.allowed = t.allowed ~= false
  if t.grounded == nil then t.grounded = true end; t.normal = t.normal or UP; return t end

local function launched(yaw)
  local s = R.new({x = 0, y = 0, z = 0}, yaw or 0)
  for _ = 1, R.LAUNCH_TICKS do R.step(s, drive({m = 0, spikeYaw = yaw or 0})) end
  return s
end

function T.launch_is_ten_ticks_at_16_along_spikes_facing()
  local s = R.new({x = 0, y = 0, z = 0}, 0)
  eq(s.launch, 10); eq(s.vx, 0); eq(s.pitch, 0xD00)
  R.step(s, drive({m = 127, stickYaw = 90, spikeYaw = 0}))
  eq(s.vx, 16); eq(s.vz, 0); eq(s.yaw, 0, "no steering during the launch")
  eq(s.launch, 9)
  -- 10 ticks * 16 = 160 PSX ahead (MEASURED ~150 in docs/gadgets_study.md)
  local x = 0
  s = R.new({x = 0, y = 0, z = 0}, 90)
  for _ = 1, 10 do R.step(s, drive({m = 0, spikeYaw = 90})); x = x + s.vz end
  eq(x, 160)
end

function T.gravity_7_a_tick_with_rise_capped()
  local s = R.new({x = 0, y = 0, z = 0}, 0)
  R.step(s, drive({})); eq(s.vy, 7)
  R.step(s, drive({})); eq(s.vy, 14)
  s.vy = -40; R.step(s, drive({})); eq(s.vy, -7, "raised to -14 then +7")
end

function T.full_stick_top_speed_41_or_42()
  local s = launched(0)
  for _ = 1, 30 do R.step(s, drive({m = 125, stickYaw = 0})) end
  eq(s.vx, 41, "m 125 (keyboard / mouse full) -> 4096 * 125 / 12288")
  for _ = 1, 5 do R.step(s, drive({m = 127, stickYaw = 0})) end
  eq(s.vx, 42)
end

function T.accelerates_4_a_tick_per_axis()
  local s = launched(0)
  s.vx = 0
  R.step(s, drive({m = 127, stickYaw = 0})); eq(s.vx, 4)
  R.step(s, drive({m = 127, stickYaw = 0})); eq(s.vx, 8)
  R.step(s, drive({m = 0})); eq(s.vx, 4, "stick released: brakes 4 a tick")
  R.step(s, drive({m = 0})); eq(s.vx, 0)
end

function T.turns_30_degrees_a_tick_toward_the_stick()
  local s = launched(0)
  R.step(s, drive({m = 127, stickYaw = 90})); near(s.yaw, R.TURN_DEG, 1e-9)
  R.step(s, drive({m = 127, stickYaw = 90})); near(s.yaw, 2 * R.TURN_DEG, 1e-9)
  R.step(s, drive({m = 127, stickYaw = 90})); near(s.yaw, 3 * R.TURN_DEG, 1e-9)
  R.step(s, drive({m = 127, stickYaw = 90})); eq(s.yaw, 90, "the last step snaps")
  R.step(s, drive({m = 0, stickYaw = -90})); eq(s.yaw, 90, "no stick: no turn")
end

function T.in_the_air_it_keeps_its_velocity()
  local s = launched(0)
  s.vx, s.vz = 30, 0
  R.step(s, drive({m = 0, grounded = false})); eq(s.vx, 30)
  R.step(s, drive({m = 127, stickYaw = 90, grounded = false})); eq(s.vx, 30); eq(s.yaw, 0)
end

function T.steep_slope_slides()
  -- 60 deg slope rising toward +x: normal (-sin60, 0, cos60): gradient x = 512 * -0.866 / 0.5 = -886 (< -512)
  local n = {x = -math.sin(math.rad(60)), y = 0, z = math.cos(math.rad(60))}
  local gx, gz = R.gradient(n)
  eq(gx, -886); eq(gz, 0)
  local s = launched(0)
  s.vx = 0
  R.step(s, drive({m = 127, stickYaw = 0, normal = n}))
  -- target x = 0 + trunc(3584 / -886) = -4 -> approach -4
  eq(s.vx, -4, "slides back down")
  local g45 = {x = -math.sin(math.rad(40)), y = 0, z = math.cos(math.rad(40))}
  s = launched(0); s.vx = 0
  R.step(s, drive({m = 127, stickYaw = 0, normal = g45})); eq(s.vx, 4, "40 deg: drives up")
end

function T.attack_body_from_speed_31()
  local s = launched(0)
  s.vx, s.vz = 30, 0
  R.step(s, drive({m = 127, stickYaw = 0})); eq(s.body, nil, "30^2 = 900 < 901")
  s.vx = 31
  R.step(s, drive({m = 127, stickYaw = 0}))
  assert(s.body); eq(s.body.r, 80); eq(s.body.attack, 0x22); eq(s.body.up, 32)
  s.vx = 40
  R.step(s, drive({m = 127, stickYaw = 0, held = false})); eq(s.body, nil, "not held: no body")
end

function T.parked_when_the_remote_is_put_away()
  local s = launched(0)
  s.vx, s.vz = 40, 10
  R.step(s, drive({held = false})); eq(s.vx, 0); eq(s.vz, 0)
  eq(s.active, true, "the car stays out")
end

function T.water_splash_ripple_and_gone_after_31()
  local s = launched(0)
  local ev = R.step(s, drive({water = true, tick = 1}))
  assert(has(ev, "splash")); eq(s.water, 1)
  local n, ripples = 1, 0
  while s.active do
    n = n + 1
    ev = R.step(s, drive({water = true, tick = n}))
    if has(ev, "ripple") then ripples = ripples + 1 end
  end
  eq(n, 31); assert(has(ev, "poof")); assert(ripples >= 3)
end

function T.enemy_hit_blasts_and_removes()
  local s = launched(0)
  local ev = R.step(s, drive({hit = true}))
  assert(has(ev, "blast") and has(ev, "poof")); eq(s.active, false)
  eq(#R.step(s, drive({})), 0, "a gone car does nothing")
end

function T.dust_every_other_tick_while_changing()
  local s = launched(0); s.vx = 0
  local ev = R.step(s, drive({m = 127, stickYaw = 0, tick = 2})); assert(has(ev, "dust"))
  ev = R.step(s, drive({m = 127, stickYaw = 0, tick = 3})); assert(not has(ev, "dust"))
end

function T.motor_pitch_follows_speed_squared()
  local s = launched(0)
  s.vx, s.vz = 0, 0; s.motor = true
  eq(R.motor(s), "stop"); eq(s.pitch, 0xD00)
  eq(R.motor(s), nil)
  s.vx = 2; eq(R.motor(s), nil, "|v| sum 2 < 3: still off")
  s.vx = 3; eq(R.motor(s), "start"); eq(s.pitch, 0xD00 + 9)
  s.vx = 41; R.motor(s); eq(s.pitch, 0xD00 + 1681)
  s.vx = 42; s.vz = 42; R.motor(s); eq(s.pitch, 0xD00 + 3528, "adds the change of speed^2 (0x2138 = the last one)")
  s.pitch = 0x1F00; s.vx, s.vz = 0, 80; R.motor(s); eq(s.pitch, 0x1FFF, "clamped")
  s.vx, s.vz = 20, 0; R.motor(s); eq(s.pitch, 0x1FFF - (6400 - 400))
  near(R.pitchPercent(0xD00), 81.25)
  near(R.pitchPercent(0xD00 + 1681), 100 * (0xD00 + 1681) / 4096)
end

function T.put_down_rules()
  eq(R.put(nil, true, false), "put")
  eq(R.put(nil, false, false), nil)
  eq(R.put(nil, true, true), nil, "posture class 0xC")
  local s = R.new({x = 0, y = 0, z = 0}, 0)
  eq(R.put(s, true, false), nil, "still launching")
  s.launch = 0
  eq(R.put(s, true, false), "replace")
  s.active = false
  eq(R.put(s, true, false), "put")
end

function T.camera_rate_from_depth()
  local a, flag = R.camRate(384, 100, 127); eq(a, 0, "not further than 384"); eq(flag, true)
  a, flag = R.camRate(400, 100, 0); eq(a, 0, "no stick"); eq(flag, false)
  -- depth 100: 10496 / 100 = 104 + 16 = 120 -> 40 -> 50 -> 40
  a = R.camRate(400, 100, 10); eq(a, 40)
  -- depth 1000: 10 + 16 = 26 -> 32 (26 * 40 / 32 = 32.5)
  a = R.camRate(400, 1000, 10); eq(a, 32)
  -- far: 10496 / 5000 = 2 + 16 = 18 -> 22
  a = R.camRate(400, 5000, 10); eq(a, 22)
  a = R.camRate(400, 100000, 10); eq(a, 20, "16 * 40 / 32")
  a = R.camRate(400, 0, 10); eq(a, 40, "depth floored at 1")
  local _, f = R.camRate(0, 0, 20); eq(f, false, "stick < 21 keeps the flag as it is")
  _, f = R.camRate(0, 0, 21); eq(f, true)
end

function T.camera_face_is_the_unit_car_direction()
  local f = R.camFace({x = 300, y = 0, z = 400}, {x = 0, y = 0, z = 0})
  eq(f.x, 2457); eq(f.z, 3276); eq(f.y, 0)
  eq(R.camFace({x = 1, y = 2, z = 3}, {x = 1, y = 2, z = 3}), nil)
end

function T.monkeys_take_the_nearer_of_car_and_spike()
  local mon, spike = {x = 0, y = 0, z = 0}, {x = 100, y = 0, z = 0}
  assert(R.carIsNearer(mon, spike, {x = 50, y = 0, z = 0}))
  assert(not R.carIsNearer(mon, spike, {x = 100, y = 0, z = 0}), "equal: Spike")
  assert(not R.carIsNearer(mon, spike, nil))
end

function T.helpers()
  eq(R.approach(10, 0, 4), 6); eq(R.approach(2, 0, 4), 0); eq(R.approach(-10, 0, 4), -6); eq(R.approach(0, 0, 4), 0)
  eq(R.trunc(-7, 2), -3); eq(R.trunc(7, 2), 3)
  local x, z = R.vec(90); eq(x, 0); eq(z, 4096)
  local dx, dy, dz = R.delta({vx = 40, vy = 8, vz = -4}); eq(dx, 10); eq(dy, -1); eq(dz, -2)
  eq(R.gradient({x = 0, y = 0, z = 0}), 0)
end

-- core/camera.lua's marked block (helper/rccar): rig +0x80 decays the yaw offset by (64 - a) / (65 - a) a tick in
-- place of the 18-still-ticks recenter (EXE 0x80049878); a face toward the car turns "behind" round Spike.
function T.camera_core_uses_the_car_rate()
  local C = dofile("addon/spikegmod/lua/spikegmod/core/camera.lua")
  local FEET = {x = 1280, y = -1536, z = -3072}
  local function cin(t)
    t = t or {}
    t.pos = {x = FEET.x, y = FEET.y, z = FEET.z}; t.face = t.face or {x = 0, z = 4096}
    t.vel = {x = 0, y = 0, z = 0}; t.stick = 0; t.grounded = true
    return t
  end
  local function rest()
    local st = C.new(cin()); st.first = false
    st.eye, st.tgt = {x = 1280, y = -2034, z = -3890}, {x = 1280, y = -1759, z = -3041}
    st.dist, st.yaw, st.yawPrev, st.still = 846, 3072, 3072, 255
    return st
  end
  local function off(st) return C.signed(st.yaw - st.base) end
  local st = rest()
  for _ = 1, 30 do C.step(st, cin({right = true})) end
  eq(off(st), 1020)
  C.step(st, cin({rcA = 40}))
  eq(off(st), C.trunc(1020 * 24, 25), "a = 40, no 18-tick wait")
  local st2 = rest()
  for _ = 1, 30 do C.step(st2, cin({right = true})) end
  C.step(st2, cin({rcA = 0})); eq(off(st2), 1020, "a = 0: the still rule (waits)")
  -- the face toward the car: base = behind that direction
  local st3 = rest()
  C.step(st3, cin({face = {x = 4096, z = 0}}))
  eq(st3.base, C.behind({x = 4096, z = 0}))
end

-- ---------------------------------------------------------------- helper/rcblast: what blows the car up
local G = dofile("addon/spikegmod/lua/spikegmod/core/gadget_rules.lua")

function T.blown_by_follows_the_exe_record_kinds()
  -- kinds 6 / 7 / 12 / 13 reach the car body (0x80078088); 8 (nets) only monkeys; 17 (the blast) only kinds 3-5;
  -- bodies never test bodies
  for _, k in ipairs({"club", "spin", "crawl_club", "pellet", "hoop", "punch", "flyer", "car", "monkey_shot", "tantrum",
                      "peel_trip"}) do
    eq(R.BLOWN_BY[k], true, k)
  end
  for _, k in ipairs({"net", "waternet", "blast", "body"}) do eq(R.BLOWN_BY[k], false, k) end
end

function T.car_body_is_the_flat_test_r16_half8()
  local feet = {x = 0, y = 0, z = 0}
  eq(R.BODY_R, 16); eq(R.BODY_HALF, 8)
  assert(R.touches({x = 31.9, y = 0, z = 8, r = 16}, feet), "horizontal < 16 + 16")
  assert(not R.touches({x = 32, y = 0, z = 8, r = 16}, feet))
  assert(R.touches({x = 0, y = 0, z = 8 + 23.9, r = 16}, feet), "vertical gap from the centre (8 u up) < 16 + 8")
  assert(not R.touches({x = 0, y = 0, z = 8 + 24, r = 16}, feet))
  -- flat, not a sphere: a corner a sphere would miss
  assert(R.touches({x = 30, y = 0, z = 8 + 22, r = 16}, feet))
end

local function sw(x, y) return {x = x or 0, y = y or 0, eyeZ = 44, feetZ = 0, fx = 1, fy = 0} end

function T.club_reaches_a_car_on_the_ground_only_with_the_blade_bodies()
  local car = {x = 50, y = 0, z = 0}
  -- club:5 frames 4 / 5: 296 / 280 PSX up, r 144: the vertical gap (> 62 u) is beyond 36 + 8
  assert(not R.volume_touches(sw(), G.VOL.club_f4[1], car))
  assert(not R.volume_touches(sw(), G.VOL.club_f5[1], car))
  -- frame 6 blade bodies (87 up): body 1 at 58 u, r 44
  assert(R.volume_touches(sw(), G.VOL.club_f6[1], car))
  assert(not R.volume_touches(sw(), G.VOL.club_f6[1], {x = 58 + 44 + 16, y = 0, z = 0}))
  assert(R.volume_touches(sw(), G.VOL.crawl_club[1], car), "crawl swing 128 up")
  -- the spin ring reaches round Spike
  assert(R.volume_touches(sw(), G.VOL.spin[1], {x = 0, y = -45, z = 0}), "behind / beside: the swept ring")
  assert(not R.volume_touches(sw(), G.VOL.spin[2], {x = 0, y = 0, z = 80}), "a car far above")
end

function T.flyer_body_only_flying_up_faster_than_7()
  eq(R.flyer_body("fly", -8 * 4096), R.FLYER_BODY)
  eq(R.flyer_body("fly", -7 * 4096), nil, "trunc(vy) must be < -7")
  eq(R.flyer_body("fly", -7.9 * 4096), nil, "truncated toward 0: -7")
  eq(R.flyer_body("fly_takeoff", -20 * 4096), nil, "anim 0x84 only")
  eq(R.flyer_body("fly", 3 * 4096), nil, "falling")
  eq(R.FLYER_BODY.up, 64); eq(R.FLYER_BODY.r, 32); eq(R.FLYER_BODY.attack, 0x12)
  -- a car on a ledge above a rising Spike: centre 64 u up r 32 -> car feet within 88 u up / 48 u across
  assert(R.touches({x = 0, y = 0, z = 64, r = 32}, {x = 40, y = 0, z = 50}))
  assert(not R.touches({x = 0, y = 0, z = 64, r = 32}, {x = 0, y = 0, z = 0}), "a car on Spike's ground: no")
end

return T
