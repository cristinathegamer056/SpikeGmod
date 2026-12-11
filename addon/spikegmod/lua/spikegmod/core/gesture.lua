-- Ape Escape's right-stick gesture engine, pure Lua (no GMod API). A port of 0x8001325C (EXE, boot EXE in
-- research/captures/fossil_field_ram1.bin; disassembly read 2026-12-09 for helper/input) plus the left-stick gait
-- class. Used on the client (real pads, mouse flick) and on the server (injected samples from the test bridge).
-- Tests: tests/lua/test_gesture.lua. Study: docs/controls_study.md section 2, research/NOTES.md "Controls (vanilla)".
--
-- Units: one sample = 1/60 s (the game writes the pad ring per VSync, MEASURED). Stick x right, y UP, signed
-- -128..127 (the game's ring: x = raw - 0x80, y = 0x7F - raw).
local M = {}

local floor, sqrt, abs = math.floor, math.sqrt, math.abs
local atan2 = math.atan2 or math.atan

M.RING = 40          -- EXE: 40-sample ring at 0x800E5320
M.PUSH_M = 125       -- EXE: idle -> push when m >= 125 (sltiu 0x7D at 0x80013960); MEASURED raw 0 swings, 1 not
M.FLICK_D2 = 0x385   -- EXE: push is a flick (8) when the squared move of the processed stick over either of the last
                     -- two sample steps is >= 901 (> 30 units), else a slow push (4) (0x800139F8..0x80013A0C)
M.RELEASE_SUM = 70   -- EXE: held -> idle when |x| + |y| < 70 on the processed sample (slti 0x46 at 0x80013B68)
M.SPIN_START = 15    -- EXE: held -> spin when |quadrant sum| >= 15 (slti 0xF at 0x80013C48)
M.SPIN_KEEP = 8      -- EXE: spin kept while sum >= 8 (cw) / <= -8 (ccw), else back to held (0x80013B20..)
M.SPIN_WINDOW = 30   -- EXE: pairs of the last 30 samples, weight (30 - age) >> 2 (0x80013A68..0x80013B18)

-- Right-stick states (0x800E549A), EXE values.
M.IDLE, M.SLOW, M.FLICK, M.CW, M.CCW, M.HELD = 0, 4, 8, 0x10, 0x20, 0x80

-- Left-stick gait classes (+0x178), EXE: 0 none, 2 walk (m 1-70), 4 jog (71-124), 8 run (>= 125).
M.GAIT_NONE, M.GAIT_WALK, M.GAIT_JOG, M.GAIT_RUN = 0, 2, 4, 8

-- Magnitude 0..127 (EXE 0x800135D8..0x8001364C): v = (x^2 + y^2) >> 7; below 21 -> 0, else (v - 21) * 127 / 106
-- (the magic 0x4D4873ED >> 5 is an exact /106), clamped to 127.
function M.mag(x, y)
  local v = floor((x * x + y * y) / 128)
  if v < 21 then return 0 end
  local m = floor((v - 21) * 127 / 106)
  if m > 127 then m = 127 end
  return m
end

-- Quadrant (EXE 0x8001413C): x > 0 -> (y >= 0 and 0 or 3); x <= 0 -> (y > 0 and 1 or 2). 0..3 run counter-clockwise
-- with y up.
function M.quadrant(x, y)
  if x > 0 then return y >= 0 and 0 or 3 end
  return y > 0 and 1 or 2
end

-- The ring stores the unit direction times m (EXE 0x80013718..: (unit4096 * m) >> 12, rounded toward zero).
-- The unit vector comes from 0x800301E0 (GTE normalise); here it is exact maths, so the last unit can differ (GUESS:
-- one unit of rounding, irrelevant to every threshold above).
local function trunc(v) if v < 0 then return -floor(-v) end return floor(v) end
function M.processed(x, y, m)
  if m == 0 then return 0, 0 end
  local r = sqrt(x * x + y * y)
  local ux, uy = trunc(x * 4096 / r), trunc(y * 4096 / r)
  return trunc(ux * m / 4096), trunc(uy * m / 4096)
end

function M.gait(m)
  if m <= 0 then return M.GAIT_NONE end
  if m <= 70 then return M.GAIT_WALK end
  if m < 125 then return M.GAIT_JOG end
  return M.GAIT_RUN
end

function M.new()
  local g = {ring = {}, idx = 0, state = M.IDLE, sum = 0, m = 0, x = 0, y = 0}
  for i = 0, M.RING - 1 do g.ring[i] = {0, 0} end
  return g
end

local function at(g, back) return g.ring[(g.idx - back) % M.RING] end

-- Quadrant-change sum over the newest 30 samples (EXE): walking from the newest sample back, each pair
-- (newer q_n, older q_o) adds (30 - age_o) >> 2 when q_o - q_n is 1 or -3 (the stick went clockwise, y up) and
-- subtracts it when -1 or 3 (counter-clockwise). Positive = clockwise.
local function spinSum(g)
  local s = 0
  local cur = at(g, 0)
  local qn = M.quadrant(cur[1], cur[2])
  for age = 1, M.SPIN_WINDOW - 1 do
    local e = at(g, age)
    local qo = M.quadrant(e[1], e[2])
    local d = qo - qn
    local w = floor((M.SPIN_WINDOW - age) / 4)
    if d == 1 or d == -3 then s = s + w elseif d == -1 or d == 3 then s = s - w end
    qn = qo
  end
  return s
end

-- Feed one 1/60 s sample (raw stick x right, y up). Returns the new state and, on the sample that starts a push,
-- "flick" or "slow" (both swing the club, MEASURED).
function M.sample(g, x, y)
  local m = M.mag(x, y)
  local px, py = M.processed(x, y, m)
  g.idx = (g.idx + 1) % M.RING
  g.ring[g.idx] = {px, py}
  g.m, g.x, g.y = m, px, py
  local st, push = g.state, nil
  if st == M.IDLE then
    g.sum = 0
    if m >= M.PUSH_M then
      local a, b, c = at(g, 0), at(g, 1), at(g, 2)
      local dNew = (a[1] - b[1]) ^ 2 + (a[2] - b[2]) ^ 2
      local dOld = (c[1] - b[1]) ^ 2 + (c[2] - b[2]) ^ 2
      if math.max(dNew, dOld) >= M.FLICK_D2 then g.state, push = M.FLICK, "flick"
      else g.state, push = M.SLOW, "slow" end
    end
  elseif st == M.FLICK or st == M.SLOW then
    g.state, g.sum = M.HELD, 0
  elseif st == M.HELD then
    if abs(px) + abs(py) < M.RELEASE_SUM then
      g.state = M.IDLE
    else
      local s = spinSum(g)
      g.sum = s
      if abs(s) >= M.SPIN_START then g.state = s > 0 and M.CW or M.CCW end
    end
  elseif st == M.CW or st == M.CCW then
    -- no release test while spinning (EXE): the sum decays as the ring ages, then held, then idle
    local s = spinSum(g)
    g.sum = s
    if s >= M.SPIN_KEEP then g.state = M.CW
    elseif s <= -M.SPIN_KEEP then g.state = M.CCW
    else g.state = M.HELD end
  else
    g.state = M.IDLE
  end
  return g.state, push
end

-- helper/flyer (begin): right-stick activity, pad +0x1BC (EXE 0x80013F08..0x80014008, after each call's samples).
-- For k = 0..38: entries (newest + k) % 40 and (newest + k + 1) % 40 of the ring (+0x170 = the newest index,
-- 0x800140A8), sum of |dx| + |dy| of the processed right stick (ring bytes 0 / 1). So the pair newest -> oldest
-- (the wrap) IS counted and the pair (newest - 1) -> newest is NOT (vanilla quirk, kept). A centred stick for 40
-- samples gives 0. The Sky Flyer's cond 62 (0x80064E6C) and action 7 (0x80065F68) compare it with 0x321 = 801.
-- +0x1BE (the left stick's activity) is not ported.
function M.activity(g)
  local a = 0
  for k = 0, M.RING - 2 do
    local p, q = g.ring[(g.idx + k) % M.RING], g.ring[(g.idx + k + 1) % M.RING]
    a = a + abs(p[1] - q[1]) + abs(p[2] - q[2])
  end
  return a
end
-- helper/flyer (end)

-- Stick out (pushed, held or spinning): the gadget stays up.
function M.isHeld(st) return st ~= M.IDLE end
-- Spin direction: 1 clockwise (club:10), -1 counter-clockwise (club:11), 0 none.
function M.spinDir(st) if st == M.CW then return 1 elseif st == M.CCW then return -1 end return 0 end

-- Stick angle as a yaw offset in degrees: stick up = 0 (away from the camera), right = -90 (GMod yaw grows
-- counter-clockwise seen from above). The world aim is the camera yaw plus this (docs/controls_study.md 7, the same
-- rule as camera-relative movement in spikegmod/camera.lua CreateMove).
function M.stickYaw(x, y) return math.deg(atan2(-x, y)) end
function M.aimYaw(camYaw, x, y)
  local a = (camYaw + M.stickYaw(x, y)) % 360
  if a > 180 then a = a - 360 end
  return a
end

-- Push direction against Spike's facing (EXE 0x80013E3C, per sample when a push starts): dot of the right stick's
-- world vector with the reference (Spike's facing: GUESS from the controls study's reading of +0x1AC) below
-- -0xB50/4096 (cos 45 deg) = event 0x40 "back". The slingback's crouch row (cond 33, EXE 0x80064BBC) looks for that
-- event among the last 10 samples.
M.BACK_COS = 0xB50 / 4096
M.BACK_WINDOW = 10
function M.isBackPush(aimYaw, facingYaw)
  return math.cos(math.rad(aimYaw - facingYaw)) < -M.BACK_COS
end

-- ------------------------------------------------------------------ sample generators (tests, test bridge)
local function rim(deg)
  local r = math.rad(deg)
  local x, y = floor(127 * math.cos(r) + 0.5), floor(127 * math.sin(r) + 0.5)
  return math.max(-128, math.min(127, x)), math.max(-128, math.min(127, y))
end
M.rim = rim

-- A flick toward stick angle `deg` (0 = right, 90 = up, maths convention, y up): `lead` centred samples, `hold`
-- samples at the rim, then `tail` centred samples. Returns a list of {x, y}.
function M.flickSamples(deg, hold, lead, tail)
  local out = {}
  for _ = 1, lead or 2 do out[#out + 1] = {0, 0} end
  local x, y = rim(deg)
  for _ = 1, hold or 4 do out[#out + 1] = {x, y} end
  for _ = 1, tail or 2 do out[#out + 1] = {0, 0} end
  return out
end

-- The stick circled at the rim: `period` samples per turn (12 = 0.20 s), `n` samples, dir 1 = clockwise (y up),
-- starting at stick angle `start` (degrees, default 90 = up). Then `tail` centred samples.
function M.circleSamples(period, n, dir, start, tail)
  local out = {}
  local a0 = start or 90
  for i = 0, n - 1 do
    local x, y = rim(a0 - (dir or 1) * 360 * i / period)
    out[#out + 1] = {x, y}
  end
  for _ = 1, tail or 0 do out[#out + 1] = {0, 0} end
  return out
end

return M
