-- [helper/race] Speed rings = vanilla dash zones (spikegmod/gm/boost.lua) and the dash run in the movement core
-- (core/movement.lua "dash" = main anim 6, EXE 0x80066EEC / 0x80061078 / motion 15 0x80062314, cond 60).
local B = dofile("addon/spikegmod/lua/spikegmod/gm/boost.lua")
local Mv = dofile("addon/spikegmod/lua/spikegmod/core/movement.lua")
local T = {}
local function eq(a, b, msg) if a ~= b then error((msg or "") .. " expected " .. tostring(b) .. " got " .. tostring(a), 2) end end
local function near(a, b, tol, msg) if math.abs(a - b) > (tol or 1e-6) then error((msg or "") .. " expected ~" .. tostring(b) .. " got " .. tostring(a), 2) end end
local function stick(m, yaw)
  local r = math.rad(yaw or 0)
  return {dx = m > 0 and math.cos(r) or 0, dy = m > 0 and math.sin(r) or 0, m = m, class = Mv.stickClass(m)}
end
local function speed(s) return math.sqrt(s.vx ^ 2 + s.vz ^ 2) / 4096 end   -- PSX per tick

function T.vanilla_numbers()
  eq(B.RING_R, 64, "half of the 512-PSX box (GAME DATA) at 0.25 u/PSX")
  eq(B.RING_UP, 64)
  near(B.DURATION, 1.0); near(B.REARM, 31 / 30)
  eq(B.SOUND, "hoop_dash", "PlaySe 39")
  eq(Mv.DASH_TICKS, 30); eq(Mv.DASH_START, 32); eq(Mv.DASH_ACCEL, 0x6000)
end

function T.rings_rearm_per_ring_and_player()
  local st = B.new()
  eq(B.hit(st, 1, 10), true)
  eq(B.active(st, 10.5), true)
  eq(B.hit(st, 1, 10.5), false, "the same ring before the re-arm")
  eq(B.hit(st, 2, 10.5), true, "another ring at once")
  eq(B.hit(st, 1, 10 + 31 / 30), true, "re-armed after 31 ticks")
  eq(B.active(st, 20), false)
  local other = B.new()
  eq(B.hit(other, 1, 10.6), true, "each player has his own")
end

function T.dash_goes_away_from_the_side_he_came_from()
  local dir, c = {x = 1, y = 0}, {x = 0, y = 0}
  near(B.dash_yaw(dir, {x = -50, y = 0}, c), 0)
  near(math.abs(B.dash_yaw(dir, {x = 50, y = 0}, c)), 180)
  near(B.dash_yaw({x = 0, y = 1}, {x = 3, y = -40}, c), 90)
end

function T.dash_starts_at_32_ramps_by_6_and_ends_in_run_after_30_ticks()
  local s = Mv.new(0)
  s.anim = "run"
  Mv.dashStart(s, 0)
  eq(s.anim, "dash"); eq(s.vx, 32 * 4096); eq(s.vz, 0)
  local prev = 32
  local sp = {}
  for i = 1, 30 do
    Mv.tick(s, {stick = stick(0), grounded = true})
    sp[i] = speed(s)
    if i < 30 then eq(s.anim, "dash", "tick " .. i) end   -- the 30th tick is already the run
  end
  near(sp[1], 38, 0.01, "+6 PSX/tick per tick (limiter 0x6000)")
  near(sp[2], 44, 0.01)
  -- along an axis the integrator clamp holds it at 64 PSX/tick (480 u/s): vanilla's Stadium zones are axis-aligned
  near(sp[10], 64, 0.01, "clamped per axis")
  eq(s.anim, "run", "row (6, cond 60, 5) after 30 ticks")
end

function T.dash_diagonal_is_faster_through_the_per_axis_clamp()
  local s = Mv.new(45)
  Mv.dashStart(s, 45)
  for _ = 1, 20 do Mv.tick(s, {stick = stick(0), grounded = true}) end
  assert(speed(s) > 85 and speed(s) <= 126.25 + 1e-6, "diagonal " .. speed(s))
end

function T.dash_turns_slowly_with_the_stick()
  local s = Mv.new(0)
  Mv.dashStart(s, 0)
  Mv.tick(s, {stick = stick(127, 90), grounded = true})
  near(s.face, 0x71 * 360 / 4096, 0.05, "turn type 1: 9.9 deg per tick")
  local f = s.face
  Mv.tick(s, {stick = stick(0), grounded = true})
  eq(s.face, f, "no stick, no turn")
end
return T
