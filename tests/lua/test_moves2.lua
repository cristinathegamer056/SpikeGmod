-- helper/moves2: slopes, wall bump, pushing, ledge hang, bars in the pure core (core/movement.lua "helper/moves2"
-- block). Evidence: docs/moves2.md (EXE = fossil_field_ram1.bin disassembly, GAME DATA = entry 8 rows / ranges).
local Mv = dofile("addon/spikegmod/lua/spikegmod/core/movement.lua")

local function eq(a, b, msg) if a ~= b then error((msg or "") .. " expected " .. tostring(b) .. " got " .. tostring(a), 2) end end
local function stick(m, yaw)
  yaw = yaw or 0
  local r = math.rad(yaw)
  return {dx = m > 0 and math.cos(r) or 0, dy = m > 0 and math.sin(r) or 0, m = m, class = Mv.stickClass(m)}
end
local function runTo(s, m, n, extra)
  for _ = 1, n do
    local inp = {stick = stick(m), grounded = true}
    for k, v in pairs(extra or {}) do inp[k] = v end
    Mv.tick(s, inp)
  end
end
local T = {}

-- ------------------------------------------------------------------ slopes
function T.gradient_from_normal()
  local gx, gz = Mv.gradient(math.sin(math.rad(45)), 0, math.cos(math.rad(45)))
  eq(gx, 512, "45 deg -> 512"); eq(gz, 0)
  gx, gz = Mv.gradient(0, 0, 1); eq(gx, 0); eq(gz, 0)
end

function T.surface_rows_from_ram_table()
  eq(Mv.SURFACE[0].fast, 49152); eq(Mv.SURFACE[0].slow, 16384); eq(Mv.SURFACE[0].e, 4096)
  eq(Mv.SURFACE[4].fast, 8192); eq(Mv.SURFACE[4].e, 256); eq(Mv.SURFACE[5].slow, 2048)
  eq(Mv.SURFACE[6].slide, true)
end

-- Running up / down a 45 deg slope along x: the target is scaled by 512 / sqrt(512^2 + 512^2) (0x8006244C) -> 30 * 0.707.
function T.slope_scales_target_per_axis()
  local s = Mv.new(0)
  runTo(s, 125, 12, {ground = {gx = 512, gz = 0}})
  local x = Mv.stepInts(s)
  eq(x, 21, "run 30 on flat -> 21 on a 45 deg slope (30 * 512 / 724)")
  local f = Mv.new(90)                                 -- running along y: the x gradient does not slow him
  for _ = 1, 12 do Mv.tick(f, {stick = stick(125, 90), grounded = true, ground = {gx = 512, gz = 0}}) end
  local _, _, z = Mv.stepInts(f)
  eq(z, 30)
end

-- Standing still on row 0: +0xEE set and |g| <= 4096 -> no push, he stays (no sliding on normal ground).
function T.no_slide_standing_on_row0()
  local s = Mv.new(0)
  runTo(s, 0, 20, {ground = {gx = 400, gz = 0}})
  eq(Mv.stepInts(s), 0)
end

-- While +0xEE is clear (accelerating), the push g * 56 is added inside the slow limit: downhill ramps faster.
function T.slope_push_while_accelerating()
  local up, down = Mv.new(0), Mv.new(0)
  Mv.tick(up, {stick = stick(125), grounded = true, ground = {gx = -300, gz = 0}})   -- downhill is -x: running uphill
  Mv.tick(down, {stick = stick(125), grounded = true, ground = {gx = 300, gz = 0}})  -- downhill +x
  Mv.tick(up, {stick = stick(125), grounded = true, ground = {gx = -300, gz = 0}})
  Mv.tick(down, {stick = stick(125), grounded = true, ground = {gx = 300, gz = 0}})
  local a, b = Mv.stepInts(up), Mv.stepInts(down)
  if not (b > a) then error("downhill should ramp faster: up " .. a .. " down " .. b) end
end

-- Row 4 (low accel 8192 / 4096 table) slides once steeper than E = 256 even at rest.
function T.row4_slides_when_steeper_than_e()
  local s = Mv.new(0)
  runTo(s, 0, 10, {ground = {gx = 400, gz = 0, row = 4}})
  local x = Mv.stepInts(s)
  if x <= 0 then error("expected a downhill drift, got " .. x) end
end

-- ------------------------------------------------------------------ wall bump
function T.wall_bump_facing_into_face_is_trip()
  local s = Mv.new(0)
  runTo(s, 125, 8)
  Mv.tick(s, {stick = stick(125), grounded = true, bump = {ux = 1, uz = 0}})   -- uphill = +x = facing: 47
  eq(s.anim, "trip"); eq(s.bumped, true); eq(s.ee, false)
end

function T.wall_bump_back_to_face_is_wall_stop_then_end()
  local s = Mv.new(0)
  runTo(s, 125, 8)
  Mv.tick(s, {stick = stick(125), grounded = true, bump = {ux = -1, uz = 0}})
  eq(s.anim, "wall_stop")
  local k = 0
  while s.anim == "wall_stop" and k < 40 do Mv.tick(s, {stick = stick(0), grounded = true}); k = k + 1 end
  eq(s.anim, "wall_stop_end", "cond 32: stopped -> 67")
  k = 0
  while s.anim == "wall_stop_end" and k < 40 do Mv.tick(s, {stick = stick(0), grounded = true}); k = k + 1 end
  eq(s.anim, "idle"); eq(k, 28, "67: 28 frames (entering tick + 27), idle on the next")
end

function T.wall_stop_end_leaves_on_stick()
  local s = Mv.new(0)
  s.anim, s.t = "wall_stop_end", 3
  Mv.tick(s, {stick = stick(60), grounded = true})
  eq(s.anim, "idle")
end

-- ------------------------------------------------------------------ pushing
local WALL = {nx = -1, ny = 0, pushable = false}        -- a wall in front of a Spike facing +x
local BLOCK = {nx = -1, ny = 0, pushable = true}

function T.walk_never_pushes()
  local s = Mv.new(0)
  runTo(s, 40, 5, {wall = WALL})
  eq(s.anim, "walk")
end

function T.jog_into_wall_strains()
  local s = Mv.new(0)
  runTo(s, 100, 3)
  eq(s.anim, "jog")
  Mv.tick(s, {stick = stick(100), grounded = true, wall = WALL})
  eq(s.anim, "push_start")
  -- 38 is motion 3: frames advance m * 32 / 4096 per tick -> 5 frames at m 100 = 6.4 ticks
  runTo(s, 100, 6, {wall = WALL}); eq(s.anim, "push_start")
  runTo(s, 100, 1, {wall = WALL}); eq(s.anim, "push_contact")
  runTo(s, 100, 1, {wall = WALL}); eq(s.anim, "push_wall")
  runTo(s, 100, 40, {wall = WALL}); eq(s.anim, "push_wall", "41 loops")
  runTo(s, 0, 1, {wall = WALL}); eq(s.anim, "idle")
end

function T.cond21_needs_30_degrees()
  local s = Mv.new(0)
  eq(Mv.cond21(s, {nx = -1, ny = 0}), true)
  eq(Mv.cond21(s, {nx = -math.cos(math.rad(29)), ny = math.sin(math.rad(29))}), true)
  eq(Mv.cond21(s, {nx = -math.cos(math.rad(31)), ny = math.sin(math.rad(31))}), false)
end

function T.push_block_moves_at_m_over_8()
  local s = Mv.new(10)                                    -- facing 10 deg off the wall: action 10 squares him up
  runTo(s, 125, 8)
  eq(s.anim, "run")
  Mv.tick(s, {stick = stick(125, 10), grounded = true, wall = BLOCK}); eq(s.anim, "push_start")
  local k = 0
  while s.anim ~= "push" and k < 40 do Mv.tick(s, {stick = stick(125, 10), grounded = true, wall = BLOCK}); k = k + 1 end
  eq(k, 18, "38 (5 frames at 125/128 per tick: 6 ticks) -> 39 (1) -> 40 (10 frames: 11 ticks) -> 42"); eq(s.anim, "push"); eq(math.floor(s.face + 0.5) % 360, 0, "turn type 10: facing = -normal")
  for _ = 1, 10 do Mv.tick(s, {stick = stick(125, 10), grounded = true, wall = BLOCK}) end
  eq(s.anim, "push")
  eq(Mv.stepInts(s), 15, "motion 11: 125 / 8 = 15 PSX/tick")
  Mv.tick(s, {stick = stick(125, 10), grounded = true, wall = WALL})
  eq(s.anim, "idle", "cond -22: the block stopped being movable")
end

function T.push_stick_back_or_side_leaves()
  for _, yaw in ipairs({180, 90}) do
    local s = Mv.new(0)
    s.anim, s.t, s.pushYaw = "push", 3, 0
    Mv.tick(s, {stick = stick(100, yaw), grounded = true, wall = BLOCK})
    eq(s.anim, "idle", "yaw " .. yaw)
  end
end

function T.push_jump()
  local s = Mv.new(0)
  s.anim, s.t, s.pushYaw = "push_wall", 3, 0
  s.jumpPending = true
  Mv.tick(s, {stick = stick(100), grounded = true, wall = WALL, jumpHeld = true})
  eq(s.anim, "jump_start")
end

function T.no_swing_while_pushing()
  local s = Mv.new(0)
  s.anim, s.t, s.pushYaw = "push_wall", 3, 0
  Mv.tick(s, {stick = stick(100), grounded = true, wall = WALL, swing = true})
  eq(s.anim, "push_wall")
end

-- ------------------------------------------------------------------ ledge
function T.ledge_grab_and_climb_by_jump()
  local s = Mv.new(0)
  s.anim, s.vy = "fall", 20 * 4096
  Mv.ledgeGrab(s)
  eq(s.anim, "ledge_hang"); eq(s.vy, 0)
  for _ = 1, 40 do Mv.tick(s, {stick = stick(0), grounded = true}) end
  eq(s.anim, "ledge_hang", "14 loops")
  s.jumpPending = true
  Mv.tick(s, {stick = stick(0), grounded = true})
  eq(s.anim, "ledge_climb")
  local k = 0
  while s.anim == "ledge_climb" and k < 40 do Mv.tick(s, {stick = stick(0), grounded = true}); k = k + 1 end
  eq(s.anim, "idle"); eq(k, 20, "15: 20 frames")
end

function T.ledge_stick_forward_climbs_back_drops()
  local s = Mv.new(0); Mv.ledgeGrab(s)
  Mv.tick(s, {stick = stick(100, 0), grounded = true}); eq(s.anim, "ledge_climb")
  s = Mv.new(0); Mv.ledgeGrab(s)
  Mv.tick(s, {stick = stick(100, 180), grounded = true})
  eq(s.anim, "fall"); eq(s.ledgeDrop, true)
  s = Mv.new(0); Mv.ledgeGrab(s)
  Mv.tick(s, {stick = stick(100, 90), grounded = true}); eq(s.anim, "ledge_hang", "sideways: nothing")
  Mv.tick(s, {stick = stick(0), grounded = true, groundBehind = true}); eq(s.anim, "ledge_climb", "cond 61")
end

-- ------------------------------------------------------------------ bars
local BAR = {dx = 1, dz = 0, len = 1024}

function T.bar_grab_hang_and_hand_over_hand()
  local s = Mv.new(0)
  Mv.barGrab(s, 4096)                                    -- at P0
  eq(s.anim, "bar_grab")
  local k = 0
  while s.anim == "bar_grab" and k < 40 do Mv.barTick(s, {stick = stick(0), bar = BAR, contact = true}); k = k + 1 end
  eq(k, 21, "61: 20 frames (grabbed between ticks), 62 on the 21st"); eq(s.anim, "bar_hang")
  Mv.barTick(s, {stick = stick(127), bar = BAR, contact = true})
  eq(s.anim, "bar_move")
  local t0 = s.barT
  for _ = 1, 16 do Mv.barTick(s, {stick = stick(127), bar = BAR, contact = true}) end
  eq(s.anim, "bar_move", "64: 17 frames")
  Mv.barTick(s, {stick = stick(127), bar = BAR, contact = true})
  eq(s.anim, "bar_hang_2")
  -- per tick t -= (4096 * 4096 / 1024) * 127 >> 15 = 63 -> 63 * 1024 / 4096 = 15.75 PSX (m / 8)
  eq(t0 - s.barT, 17 * 63, "17 ticks of 63")
  Mv.barTick(s, {stick = stick(127), bar = BAR, contact = true}); eq(s.anim, "bar_move_2")
end

function T.bar_no_move_while_hanging_still()
  local s = Mv.new(0)
  Mv.barGrab(s, 2048); s.anim = "bar_hang"
  for _ = 1, 30 do Mv.barTick(s, {stick = stick(0), bar = BAR, contact = true}) end
  eq(s.barT, 2048); eq(s.anim, "bar_hang")
end

function T.bar_ends_clamp()
  local s = Mv.new(0)
  Mv.barGrab(s, 30); s.anim = "bar_move"
  Mv.barTick(s, {stick = stick(127), bar = BAR, contact = true})
  eq(s.barT, 0)
end

function T.bar_jump_and_drop()
  local s = Mv.new(0)
  Mv.barGrab(s, 2048)
  s.jumpPending = true
  eq(Mv.barTick(s, {stick = stick(0), bar = BAR, contact = true}), nil, "no jump during 61")
  s.anim = "bar_hang"; s.jumpPending = true
  eq(Mv.barTick(s, {stick = stick(127), bar = BAR, contact = true}), "jump")
  eq(s.anim, "djump_start"); eq(s.vy, -64 * 4096); eq(Mv.stepInts(s), 16)
  local d = Mv.new(0); Mv.barGrab(d, 2048); d.anim = "bar_hang"
  eq(Mv.barTick(d, {stick = stick(0), bar = BAR, contact = false}), "drop")
  eq(d.anim, "fall")
end

function T.bar_turns_toward_stick()
  local s = Mv.new(0); Mv.barGrab(s, 2048); s.anim = "bar_hang"
  Mv.barTick(s, {stick = stick(100, 90), bar = BAR, contact = true})
  if math.abs(s.face - 29.98) > 0.1 then error("0x155 step, got " .. s.face) end
end

return T
