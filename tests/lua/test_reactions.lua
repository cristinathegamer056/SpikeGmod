-- Spike's reactions in the movement core (core/movement.lua, helper/react): knockback, hurt, trip, hard landing,
-- swim hurt, blink. Values: EXE contact handler 0x80066FC8, tables 0x800B0250 / 0x800B0264, main-set rows and
-- ranges (disc entry 8). docs/moves_study.md "Reactions".
local Mv = dofile("addon/spikegmod/lua/spikegmod/core/movement.lua")

local function eq(a, b, msg) if a ~= b then error((msg or "") .. " expected " .. tostring(b) .. " got " .. tostring(a), 2) end end
local function near(a, b, tol, msg)
  if math.abs(a - b) > tol then error((msg or "") .. " expected " .. tostring(b) .. " +- " .. tol .. " got " .. tostring(a), 2) end
end
local function still() return {dx = 0, dy = 0, m = 0, class = 0} end
local function run(yaw)
  local r = math.rad(yaw or 0)
  return {dx = math.cos(r), dy = math.sin(r), m = 125, class = 8}
end

-- ticks on the ground until anim changes away from `name` (or n ticks); returns ticks spent
local function ticksIn(s, name, inp, n)
  local k = 0
  while s.anim == name and k < (n or 500) do Mv.tick(s, inp); k = k + 1 end
  return k
end

local T = {}

function T.tables_from_the_exe()
  eq(Mv.KNOCK_TABLE[0][1], 0); eq(Mv.KNOCK_TABLE[0][2], 682)
  eq(Mv.KNOCK_TABLE[1][1], 24); eq(Mv.KNOCK_TABLE[2][1], 40); eq(Mv.KNOCK_TABLE[4][2], 170)
  eq(Mv.BUMP_TABLE[0], 24); eq(Mv.BUMP_TABLE[2], 0); eq(Mv.BUMP_TABLE[5], 40)
end

function T.monkey_bullet_knockdown_chain_and_blink()
  -- knock 0x200 (bullet): table [0] = speed 0 -> anim 29 in place, then 30 / 31 / 32 / 33 -> idle
  local s = Mv.new(0)
  eq(Mv.react(s, 1, 0, 0x200), "knock")
  eq(s.face, 0, "faces the shooter (+x)")
  eq(s.vx, 0); eq(s.vy, 0)
  local g = {grounded = true, stick = run(90)}           -- the stick is ignored the whole time
  eq(ticksIn(s, "knock", g), 6, "29: 5 frames (+1: the hit lands between ticks)")
  eq(s.anim, "knock_air")
  eq(ticksIn(s, "knock_air", g), 1, "30 -> 31 on the ground")
  eq(ticksIn(s, "knock_land", g), 13)
  eq(ticksIn(s, "knock_lie", g), 14)
  eq(s.anim, "knock_getup"); eq(s.blink, 15, "action 37 at 32 -> 33")
  eq(ticksIn(s, "knock_getup", g), 15)
  eq(s.anim, "idle"); eq(s.blink, 15, "action 37 again at 33 -> idle")
  eq(s.face, 0, "never turned"); eq(s.vx, 0)
  -- protected the whole time (class D) and while the blink runs
  assert(Mv.protected(s))
  for _ = 1, 15 do Mv.tick(s, {grounded = true, stick = still()}) end
  eq(s.blink, 0); assert(not Mv.protected(s))
end

function T.blocked_while_protected()
  local s = Mv.new(0)
  Mv.react(s, 1, 0, 0x200)
  eq(Mv.react(s, 1, 0, 0x200), nil, "class D ignores contacts")
  eq(Mv.trip(s), false)
  local b = Mv.new(0); b.blink = 3
  eq(Mv.react(b, 1, 0, 0x200), nil, "blink ignores contacts")
end

function T.tantrum_blast_throws_back()
  -- knock 0x201: 24 PSX/tick at 682/4096 turn (60 deg): 12 back, 20.8 up
  local s = Mv.new(0)
  Mv.react(s, 1, 0, 0x201)
  eq(s.anim, "knock")
  near(s.vx / 4096, -12, 0.05, "pushed away from the monkey (rcos(682) = 2052)")
  near(s.vy / 4096, -24 * math.sin(682 * 2 * math.pi / 4096), 0.01, "thrown up")
  eq(s.face, 0, "still faces the monkey")
  -- first tick on the ground: not caught (vy < 0), gravity applies, slide x 4000/4096
  Mv.tick(s, {grounded = true})
  assert(s.vy < 0 and s.vy > -24 * 4096)
  near(s.vx / 4096, -12 * 4000 / 4096, 0.05)
  -- in the air until landing: knock (5) then knock_air
  for _ = 1, 5 do Mv.tick(s, {grounded = false}) end
  eq(s.anim, "knock_air")
  while s.vy < 0 do Mv.tick(s, {grounded = false}) end
  Mv.tick(s, {grounded = true})
  eq(s.anim, "knock_land")
  Mv.tick(s, {grounded = true})
  assert(math.abs(s.vx) < 12 * 4096, "motion 6 stops the slide")
end

function T.bump_hurt_2_zero_speed()
  -- tantrum bump 0x102: table 0x800B0264[2] = 0 -> anim 27 (21 frames), stop dead, face the monkey
  local s = Mv.new(90)
  for _ = 1, 10 do Mv.tick(s, {grounded = true, stick = run(90)}) end
  assert(s.vx ~= 0 or s.vz ~= 0)
  eq(Mv.react(s, 0, -1, 0x102), "hurt_2")
  eq(s.vx, 0); eq(s.vz, 0); eq(s.face, 270)
  eq(ticksIn(s, "hurt_2", {grounded = true, stick = run(90)}), 22, "21 frames + the hit tick")
  eq(s.anim, "idle")
end

function T.hurt_28_pushes_back()
  local s = Mv.new(0)
  eq(Mv.react(s, 1, 0, 0x100), "hurt")
  eq(s.vx, -24 * 4096, "table [0] = 24 back")
  Mv.tick(s, {grounded = true})
  eq(s.vx, Mv.trunc(-24 * 4096 * 4000 / 4096), "slide")
  eq(ticksIn(s, "hurt", {grounded = true}) + 1, 18, "17 frames + the hit tick")
end

function T.seventh_bump_knocks_down()
  local s = Mv.new(0)
  for i = 1, 7 do eq(Mv.react(s, 1, 0, 0x102), "hurt_2", "bump " .. i) end
  eq(s.bumps, 6, "first hit resets, the next six count")
  eq(Mv.react(s, 1, 0, 0x102), "knock", "+0xEF >= 6 -> 0x202")
  near(s.vx / 4096, -20, 0.05, "table [2] = 40 at 60 deg")
end

function T.launch_43_air_control_and_landing()
  local s = Mv.new(0)
  eq(Mv.react(s, 1, 0, 0x404), "launch")
  eq(s.face, 180, "faces away")
  near(s.vy / 4096, -160 * math.sin(170 * 2 * math.pi / 4096), 0.01)
  Mv.tick(s, {grounded = false, stick = run(90)})
  eq(s.face, (180 - 360 * 0x155 / 4096) % 360 + 0, "turn type 2 toward the stick")
  while s.vy < 0 do Mv.tick(s, {grounded = false}) end
  Mv.tick(s, {grounded = true})
  eq(s.anim, "idle")
end

function T.trip_slows_then_gets_up()
  local s = Mv.new(0)
  for _ = 1, 10 do Mv.tick(s, {grounded = true, stick = run(0)}) end
  eq(Mv.stepInts(s), 30)
  assert(Mv.trip(s))
  local v0 = s.vx
  eq(s.anim, "trip"); eq(s.vx, v0, "velocity kept on the trip")
  local sp = {}
  for _ = 1, 8 do Mv.tick(s, {grounded = true, stick = run(0)}); sp[#sp + 1] = Mv.stepInts(s) end
  eq(table.concat(sp, ","), "26,22,18,14,10,6,2,0", "motion 6: 4/tick limiter, stick ignored")
  eq(s.anim, "trip_end", "cond 32 at |v| <= 4")
  eq(ticksIn(s, "trip_end", {grounded = true}), 13)
  eq(s.anim, "idle")
end

function T.trip_jump_out()
  local s = Mv.new(0)
  Mv.trip(s)
  s.jumpPending = true
  Mv.tick(s, {grounded = true, jumpHeld = true})
  eq(s.anim, "jump_start")
  assert(s.vy < 0)
end

function T.hard_landing_after_a_long_fall()
  local s = Mv.new(0)
  s.anim = "fall"
  while not Mv.hardLanding(s) do Mv.tick(s, {grounded = false}) end
  Mv.tick(s, {grounded = true})
  eq(s.anim, "hard_land", "landing action 12 -> anim 75")
  eq(ticksIn(s, "hard_land", {grounded = true, stick = run(0)}), 64, "64 frames, no control")
  eq(s.anim, "idle")
  -- a jump that ends at the cap the same way (counter >= 6)
  local j = Mv.new(0)
  j.anim = "jump"; j.vy = Mv.VMAX_Y; j.fallCap = 6
  Mv.tick(j, {grounded = true})
  eq(j.anim, "hard_land")
  -- short fall: normal landing
  local f = Mv.new(0)
  f.anim = "fall"; f.fallCap = 5; f.vy = Mv.VMAX_Y
  Mv.tick(f, {grounded = true})
  eq(f.anim, "fall_land")
end

function T.swim_hurt_and_blink()
  local s = Mv.new(0)
  s.anim = "swim"; s.air = 600
  eq(Mv.react(s, 0, 1, 0x200), "swim_hurt")
  eq(s.vz, -16 * 4096); eq(s.blink, 15)
  assert(Mv.protected(s))
  local inp = {stick = still(), surface = true}
  for _ = 1, 14 do Mv.swimTick(s, inp) end
  eq(s.anim, "swim_hurt")
  Mv.swimTick(s, inp)
  eq(s.anim, "swim_idle", "76 -> 71 (then idle with no stick)")
end

function T.swing_does_not_override_a_reaction()
  local s = Mv.new(0)
  Mv.react(s, 1, 0, 0x200)
  Mv.tick(s, {grounded = true, swing = true, swingFacing = 90})
  eq(s.anim, "knock"); eq(s.face, 0)
end

function T.classes_for_the_camera()
  eq(Mv.CLASS.crawl, 8); eq(Mv.CLASS.jump, 4); eq(Mv.CLASS.knock_lie, 13); eq(Mv.CLASS.trip, 10)
  eq(Mv.CLASS.walk, 2); eq(Mv.CLASS.run, 3); eq(Mv.CLASS.idle, 1)
end

return T
