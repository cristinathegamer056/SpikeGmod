-- core/gesture.lua: the port of Ape Escape's right-stick gesture engine 0x8001325C. Numbers from
-- docs/controls_study.md / research/NOTES.md "Controls (vanilla)" and the study's own traces.
local G = dofile("addon/spikegmod/lua/spikegmod/core/gesture.lua")
local TR = dofile("tests/lua/data_stick_traces.lua")
local T = {}

local function feed(g, list) local st for _, s in ipairs(list) do st = G.sample(g, s[1], s[2]) end return st end

function T.test_magnitude_thresholds_measured()
  -- MEASURED: raw ry 0 (y 127) swings = m 125; raw 1 (y 126) = m 123 does not; diagonal 90/89 = m 124
  assert(G.mag(0, 127) == 125, G.mag(0, 127))
  assert(G.mag(0, 126) == 123, G.mag(0, 126))
  assert(G.mag(90, 89) == 124, G.mag(90, 89))
  assert(G.mag(-128, 0) == 127 and G.mag(127, 127) == 127)   -- clamped
  -- dead zone: (x^2 + y^2) >> 7 must reach 22 (radius ~53, "~52" in the study)
  assert(G.mag(0, 53) == 0 and G.mag(0, 54) == 1)
  assert(G.mag(0, 0) == 0 and G.mag(0, -1) == 0)
end

function T.test_quadrants_exe()
  -- 0x8001413C: x > 0 -> y >= 0 ? 0 : 3; x <= 0 -> y > 0 ? 1 : 2
  assert(G.quadrant(5, 0) == 0 and G.quadrant(5, -1) == 3)
  assert(G.quadrant(0, 5) == 1 and G.quadrant(0, 0) == 2 and G.quadrant(-5, -5) == 2)
end

function T.test_gaits()
  assert(G.gait(0) == G.GAIT_NONE and G.gait(1) == G.GAIT_WALK and G.gait(70) == G.GAIT_WALK)
  assert(G.gait(71) == G.GAIT_JOG and G.gait(124) == G.GAIT_JOG and G.gait(125) == G.GAIT_RUN)
end

function T.test_flick_vs_slow_push()
  local g = G.new()
  feed(g, {{0, 0}, {0, 0}})
  local st, push = G.sample(g, 0, 127)          -- centre -> rim in one 1/60 s sample: a flick
  assert(st == G.FLICK and push == "flick")
  assert(G.sample(g, 0, 127) == G.HELD)          -- next sample: held
  local h = G.new()
  local p
  for y = 0, 120, 10 do G.sample(h, 0, y) end    -- slow push: 10 units per sample
  st, p = G.sample(h, 0, 127)
  assert(st == G.SLOW and p == "slow", st)
end

function T.test_near_rim_does_not_push()
  local g = G.new()
  for _ = 1, 20 do assert(G.sample(g, 0, 126) == G.IDLE) end
  assert(G.sample(g, 90, 89) == G.IDLE)
end

function T.test_release_below_70()
  local g = G.new()
  feed(g, {{0, 0}, {0, 127}, {0, 127}})
  assert(g.state == G.HELD)
  -- processed |x| + |y| >= 70 keeps it held, below releases (EXE slti 0x46)
  G.sample(g, 0, 105)                              -- m ~ 83
  assert(g.state == G.HELD, g.state)
  G.sample(g, 0, 70)                               -- m ~ 26 -> |x|+|y| < 70
  assert(g.state == G.IDLE, g.state)
end

local function firstSpin(period, dir, start, n)
  local g = G.new()
  feed(g, {{0, 0}, {0, 0}})
  for i, s in ipairs(G.circleSamples(period, n or 180, dir, start)) do
    local st = G.sample(g, s[1], s[2])
    if st == G.CW or st == G.CCW then return i, st end
  end
end

function T.test_spin_needs_fast_circles()
  -- Steady circles at the rim. Fast (0.5 s per turn) spins both ways, slow (0.8 s per turn) never does.
  -- (The study's "0.20 s spins, 0.25 s does not" were the script's intended periods; its own traces show the
  -- injection ran ~3x slower: S_cw020 really turned in ~0.6 s and spun, E_circle ~1.5 s and did not.)
  local i, st = firstSpin(30, 1, 45)
  assert(i and st == G.CW, "cw 0.5 s")
  i, st = firstSpin(30, -1, 45)
  assert(i and st == G.CCW, "ccw 0.5 s")
  assert(firstSpin(48, 1, 45) == nil and firstSpin(48, -1, 45) == nil)
end

function T.test_spin_stops_when_circling_stops()
  local g = G.new()
  feed(g, {{0, 0}})
  feed(g, G.circleSamples(24, 90, 1, 45))
  assert(g.state == G.CW)
  local n = 0
  repeat n = n + 1; G.sample(g, 90, 90) until g.state ~= G.CW or n > 60
  assert(g.state == G.HELD and n < 30, n)            -- sum decays below 8 within the 0.5 s window
end

-- Replays of the study's injected stick (2 samples per 30 Hz tick): spin or not, as traced.
local function replayStates(sch)
  local g, k, cur, seen = G.new(), 1, {0, -1}, {}
  for t = sch[1][1], sch[#sch][1] + 20 do
    while k <= #sch and sch[k][1] <= t do cur = {sch[k][2], sch[k][3]}; k = k + 1 end
    for _ = 1, 2 do local st = G.sample(g, cur[1], cur[2]); seen[st] = seen[st] or t end
  end
  return seen
end

function T.test_replay_study_circles()
  local s = replayStates(TR.S_cw020)
  assert(s[G.CW] and not s[G.CCW] and s[G.FLICK] == 1231, s[G.FLICK])
  s = replayStates(TR.S_ccw015)
  assert(s[G.CCW] and not s[G.CW])
  s = replayStates(TR.E_circle_cw)
  assert(s[G.FLICK] == 1236 and not s[G.CW] and not s[G.CCW])   -- traced: swing + hold, no spin
end

function T.test_aim_is_camera_relative()
  assert(G.stickYaw(0, 127) == 0)                         -- up = away from the camera
  assert(math.abs(G.stickYaw(127, 0) + 90) < 1e-9)        -- right
  assert(math.abs(G.aimYaw(90, 127, 0) - 0) < 1e-9)       -- camera looking +y, stick right -> +x
  assert(math.abs(math.abs(G.aimYaw(0, 0, -127)) - 180) < 1e-9)
end

function T.test_generators()
  local f = G.flickSamples(90, 3, 1, 1)
  assert(#f == 5 and f[2][1] == 0 and f[2][2] == 127 and f[5][2] == 0)
  local c = G.circleSamples(12, 12, 1, 90)
  assert(#c == 12 and c[1][2] == 127 and c[4][1] == 127)  -- clockwise: up, then right after a quarter turn
end

return T
