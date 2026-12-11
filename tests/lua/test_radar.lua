-- Monkey Radar core (spikegmod/core/radar.lua): the vanilla signal, beam turn, looks, sounds, rumble, close-up and
-- HUD numbers (EXE values cited in the module and docs/radar.md).
local T = {}
local R = dofile("addon/spikegmod/lua/spikegmod/core/radar.lua")

local function near(a, b, e) return math.abs(a - b) < (e or 1e-6) end

-- ------------------------------------------------------------------ turn
function T.test_beam_turns_30_degrees_per_tick_then_snaps()
  assert(near(R.TURN_DEG, 341 * 360 / 4096))
  local y = R.turn(90, 0)                          -- MEASURED film_2_right: (0, 4096) -> (2046, 3548) -> (4094, 6)
  assert(near(y, 90 - R.TURN_DEG), y)
  y = R.turn(y, 0); assert(near(y, 90 - 2 * R.TURN_DEG), y)
  y = R.turn(y, 0); assert(near(y, 90 - 3 * R.TURN_DEG), y)  -- 0.088 deg left: the measured (4094, 6)
  y = R.turn(y, 0); assert(y == 0)
  assert(near(R.turn(170, -170), -180 + 10 + 0) or near(R.turn(170, -170), 180), R.turn(170, -170))   -- wraps
  assert(R.turn(10, 20) == 20)
  assert(R.turn(nil, 45) == 45)
end

-- ------------------------------------------------------------------ signal
function T.test_weight_near_and_far()
  -- straight ahead along +x, beam +x (4096, 0)
  assert(R.weight(512, 0, 4096, 0) == math.floor(4096 / 129) + 2)            -- 33 (near formula at the edge)
  assert(R.weight(513, 0, 4096, 0) == math.floor(549 * 4096 / (math.floor(549 * 513 / 4) + 1)) + 2)
  assert(R.weight(4, 0, 4096, 0) == 4096 / 2 + 2)
  assert(R.weight(2000, 0, 4096, 0) == 10, R.weight(2000, 0, 4096, 0))
  assert(R.weight(0, 0, 4096, 0) == nil)                                     -- on the reference point
  -- cone edge: dot >= 0xDDC (30 deg). 29 deg in, 31 deg out.
  local function at(deg, d) return R.weight(math.floor(d * math.cos(math.rad(deg))), math.floor(d * math.sin(math.rad(deg))), 4096, 0) end
  assert(at(29, 1000) ~= nil and at(31, 1000) == nil)
  assert(at(29, 1000) < at(0, 1000))                                        -- far: weaker off-axis
  assert(at(29, 400) == at(0, 400))                                         -- near: distance only
end

function T.test_signal_reference_is_behind_spike()
  -- v = monkey - spike + facing / 32: the reference point is 128 PSX (32 GMod units) behind Spike.
  local spike = {x = 0, y = 0}
  local n = R.signal(spike, 0, 0, {{x = 500, y = 0}})       -- ahead: d = 2000 + 128
  assert(n == R.weight(2128, 0, 4096, 0) and n == 9, n)
  assert(R.signal(spike, 0, 180, {{x = 500, y = 0}}) == 0)  -- beam backward: nothing
  n = R.signal(spike, 0, 180, {{x = -500, y = 0}})          -- behind: d = 2000 - 128
  assert(n == R.weight(1872, 0, 4096, 0), n)
  assert(R.signal(spike, 0, 180, {{x = -30, y = 0}}) == 0)  -- 120 PSX behind Spike = 8 in FRONT of the reference
  assert(R.signal(spike, 0, 180, {{x = -33, y = 0}}) == 32) -- 132 behind = 4 behind the reference: 4096/2 + 2, capped
  -- facing matters, not the beam: facing 90 moves the reference to -y
  assert(R.signal(spike, 90, 0, {{x = 500, y = 0}}) == R.weight(2000, 128, 4096, 0))
end

function T.test_signal_sums_caps_and_picks_the_strongest()
  local spike = {x = 0, y = 0}
  local mk = {{x = 500, y = 0}, {x = 300, y = 0}, {x = 0, y = 500}}
  local n, best = R.signal(spike, 0, 0, mk)
  local w1 = R.weight(2000 + 128, 0, 4096, 0)
  local w2 = R.weight(1200 + 128, 0, 4096, 0)
  assert(n == w1 + w2 and best == 2, n .. " " .. tostring(best))
  n = R.signal(spike, 0, 0, {{x = 10, y = 0}, {x = 12, y = 0}})
  assert(n == 32)                                          -- cap
  n, best = R.signal(spike, 0, 0, {})
  assert(n == 0 and best == nil)
end

-- ------------------------------------------------------------------ looks
function T.test_beam_colour_uv_blink()
  assert(select(1, R.beam_color(0)) == 0x20)
  local r, g, b = R.beam_color(1); assert(r == 40 and g == 20 and b == 20)
  r, g, b = R.beam_color(20); assert(r == 192 and g == 96)
  r, g, b = R.beam_color(21); assert(r == 255 and g == 127 and b == 127)
  local u, v = R.beam_uv(33, 5); assert(u == 0 and v == 1)
  u, v = R.beam_uv(31, 0); assert(u == 32 and v == 31)
  assert(R.blink(0, 1) and R.blink(9, 1) and not R.blink(10, 1) and not R.blink(38, 1))
  assert(R.blink(39, 1) and R.blink(78, 1) and not R.blink(49, 1))   -- period 40 - n = 39
  assert(R.blink(5, 0) == false)
  for f = 0, 20 do assert(R.blink(f, 32)) end                         -- n = 32: period 8 < 10, always on
  assert(R.screen_angle(1, true) == 128 and R.screen_angle(32, true) == 0 and R.screen_angle(5, false) == 0)
end

function T.test_pitch_and_rumble()
  assert(R.pitch(0) == 1 and near(R.pitch(32), (4096 + 2560) / 4096))
  assert(R.rumble_value(1) == 44 and R.rumble_value(32) == 168 and R.RUMBLE_TICKS == 2)
end

function T.test_audio_state_machine()
  local st = {}
  local o = R.audio(st, true, 0); assert(o.start == "radar_idle" and #o.stop == 0)
  o = R.audio(st, true, 0); assert(o.start == nil and o.rumble == nil)
  o = R.audio(st, true, 5); assert(o.start == "radar_signal" and o.stop[1] == "radar_idle" and o.rumble == nil and o.pitch == nil)
  o = R.audio(st, true, 5); assert(o.start == nil and o.rumble == 60 and near(o.pitch, R.pitch(5)))
  o = R.audio(st, true, 0); assert(o.stop[1] == "radar_signal" and o.start == "radar_idle")
  o = R.audio(st, false, 0); assert(o.stop[1] == "radar_idle" and not st.idle and not st.signal)
  o = R.audio(st, false, 0); assert(#o.stop == 0)
end

-- ------------------------------------------------------------------ step / forget
function T.test_step_turns_beam_and_remembers()
  local st = R.new(0)
  local a, b = {}, {}
  R.step(st, {on = true, stickYaw = 90, facing = 0, spike = {x = 0, y = 0}, monkeys = {{x = 0, y = 100, ent = a}}})
  assert(near(st.yaw, R.TURN_DEG) and st.n == 0 and st.target == nil)
  R.step(st, {on = true, stickYaw = 90, facing = 0, spike = {x = 0, y = 0}, monkeys = {{x = 0, y = 100, ent = a}}})
  R.step(st, {on = true, stickYaw = 90, facing = 0, spike = {x = 0, y = 0}, monkeys = {{x = 0, y = 100, ent = a}}})
  R.step(st, {on = true, stickYaw = 90, facing = 0, spike = {x = 0, y = 0}, monkeys = {{x = 0, y = 100, ent = a}}})
  assert(st.yaw == 90 and st.n > 0 and st.target == a, st.yaw)
  R.step(st, {on = false, facing = 0, spike = {x = 0, y = 0}, monkeys = {}})
  assert(st.n == 0 and st.target == a and near(st.yaw, 90 - R.TURN_DEG))   -- remembered after the beam stops
  R.forget(st, function(e) return e ~= a end)
  assert(st.target == nil)
  R.forget(st, function() return false end)
  local _ = b
end

-- ------------------------------------------------------------------ in-hand draw
function T.test_screen_transforms()
  local Rm, t = R.screen_local(1, 0)
  assert(near(t[1], 1) and near(t[2], 1) and near(t[3], -32))             -- (4, 128, 4) -> (x, z, -y) / 4
  -- Ry(+90 deg) in PSX maps PSX x -> -z (c 0 s / 0 1 0 / -s 0 c): in the bone frame x -> (C . (0, 0, -1)) = (0, -1, 0)
  assert(near(Rm[1][1], 0, 1e-9) and near(Rm[2][1], -1, 1e-9) and near(Rm[3][1], 0, 1e-9))
  local _, t2 = R.screen_local(2, 0)
  assert(near(t2[2], -16))
  -- the spin is about the screen's own x axis: at a = 1024 (90 deg) the PSX y axis turns to z
  local A = R.mul(R.ry(0), R.rx(1024))
  assert(near(A[3][2], 1, 1e-9) and near(A[2][2], 0, 1e-9))
  -- proper rotations
  for _, a in ipairs({0, 300, 2048}) do
    local M = R.screen_local(1, a)
    local det = M[1][1] * (M[2][2] * M[3][3] - M[2][3] * M[3][2]) - M[1][2] * (M[2][1] * M[3][3] - M[2][3] * M[3][1])
      + M[1][3] * (M[2][1] * M[3][2] - M[2][2] * M[3][1])
    assert(near(det, 1, 1e-9))
  end
  assert(R.head_yaw(0) == 90 and R.head_yaw(135) == -135)
  local tip = R.psx_vec(R.TIP[1], R.TIP[2], R.TIP[3])
  assert(near(tip[1], 0.5) and near(tip[2], -6.25) and near(tip[3], -51.25))
end

-- ------------------------------------------------------------------ close-up
function T.test_closeup_numbers()
  assert(R.flash_value(0) == 200 and R.flash_value(1) == 140 and R.flash_value(2) == 80 and R.flash_value(3) == nil)
  local inp = R.closeup_input({x = 10, y = -20, z = 30}, 4096, 0, nil)
  assert(inp.pos.y == -148 and inp.face.x == -4096 and inp.face.z == 0 and inp.vel.x == 0)
  local r, l, u, d = R.closeup_dpad(100, 127, 0); assert(not r and not l and not u and not d)
  r, l, u, d = R.closeup_dpad(128, 127, -128); assert(r and not l and not u and d)
  r, l, u, d = R.closeup_dpad(101, -1, 5); assert(l and u)
end

function T.test_chip_and_panel()
  local c = R.chip(4, true)
  assert(c[1].icon == 2 and c[1].x == 0x18 and c[1].y == 0xB8 and c[3].icon == 6 and c[2].icon == 4 and c[4].icon == 0)
  assert(R.chip(3, true)[1].icon == 1 and R.chip(4, false)[1].icon == 1)
  local s = R.stats(3111); assert(s.level == 3 and s[1] == 1 and s[2] == 1 and s[3] == 1)
  s = R.stats(4235); assert(s.level == 4 and s[1] == 2 and s[2] == 3 and s[3] == 5)
  assert(R.cam_u(16) == 0 and R.cam_u(0) == 0x18 and R.cam_u(15) == 0x18 and R.cam_u(31) == 0)
  local p = R.pips(1, 2)
  assert(#p == 5 and p[1].lit and p[2].lit and not p[3].lit and p[1].x == 0x128 and p[5].x == 0x128 + 32 and p[1].y == 0x30)
  local t = R.panel_tiles(0x1C, 0x14, 0x50, 0x18)
  assert(#t == 10 * 3)
  assert(t[1].u == 0x80 and t[1].v == 0xA0 and t[2].u == 0x88 and t[10].u == 0x90 and t[11].v == 0xA8 and t[30].v == 0xB0)
  -- every atlas rect inside the atlas, no overlaps
  local rects = {}
  for name, r in pairs(R.ATLAS) do
    assert(r[1] + r[3] <= R.ATLAS_W and r[2] + r[4] <= R.ATLAS_H, name)
    for n2, q in pairs(rects) do
      assert(r[1] >= q[1] + q[3] or q[1] >= r[1] + r[3] or r[2] >= q[2] + q[4] or q[2] >= r[2] + r[4], name .. "/" .. n2)
    end
    rects[name] = r
  end
end

-- ------------------------------------------------------------------ allowed / drawn
function T.test_allowed_refuses_the_vanilla_anims_and_ladders_hide_it()
  assert(R.allowed(true, nil) and R.allowed(true, "idle") and R.allowed(true, "crawl_swing"))
  assert(not R.allowed(false, "idle"), "HP 0")
  for _, a in ipairs({"hurt_2", "hurt", "knock", "knock_air", "knock_land", "knock_lie", "knock_getup", "trip",
                      "trip_end"}) do assert(not R.allowed(true, a), a) end      -- anims 27-33, 47 / 48
  assert(R.drawn("walk") and R.drawn(nil) and not R.drawn("ladder"))           -- 0x8009A4E8: anims 56-60
end

return T
