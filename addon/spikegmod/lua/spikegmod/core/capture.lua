-- [helper/capture] The capture, vanilla game mode 8 (pure Lua: no GMod calls; tests/lua/test_capture.lua).
-- What Ape Escape does for the 38 ticks after the net catches a monkey, besides the effect (core/catch_fx.lua):
-- the caught monkey struggles in the net, Spike is frozen, and a scripted camera circles him. docs/capture.md has the
-- evidence. Tags: EXE = read in the code (research/NOTES.md "Capture (helper/capture)"), MEASURED = write traces in
-- the research copy (Fossil Field slot 7, two catches, one per camera direction), GAME DATA, CHOICE, GUESS.
-- Units: PSX (x, y DOWN, z; 4096 = one turn / unit vector) unless a name says GMod.
local M = {}

M.TICK = 1 / 30
M.TICKS = 38                 -- EXE 0x8007B5FC / MEASURED: mode 8 runs 38 ticks (C 38 -> 0), Spike frozen meanwhile

-- ------------------------------------------------------------------ helpers (the camera core's float stand-ins)
local floor, pi = math.floor, math.pi
local atan2 = math.atan2 or math.atan
local function trunc(a, b)
  local q = a / (b or 1)
  if q >= 0 then return floor(q) end
  return -floor(-q)
end
local function sra(a, n) return floor(a / 2 ^ n) end
local function rcos(a) return floor(4096 * math.cos(a * 2 * pi / 4096) + 0.5) end
local function rsin(a) return floor(4096 * math.sin(a * 2 * pi / 4096) + 0.5) end
M.trunc = trunc

-- ------------------------------------------------------------------ Spike frozen
-- EXE: mode 8 runs only 0x8007C2A0 (Spike drawn in his pose, not updated). MEASURED: Spike's frame +0x5C stays put for
-- the 38 ticks (net:0 frame 9) and moves on on tick 38. Port: the catching player's controls, movement, gadget ticks
-- and anim hold for TICKS ticks from the catch (everyone else plays on: user decision, multiplayer).
function M.tick(start, now)
  if not start or start <= 0 or not now then return nil end
  local k = floor((now - start) / M.TICK + 1e-6)
  if k < 0 then return nil end
  return k
end
function M.locked(start, now)
  local k = M.tick(start, now)
  return k ~= nil and k < M.TICKS
end

-- ------------------------------------------------------------------ the monkey in the net
-- EXE 0x8007BED0: the copy sits at the midpoint of net points P0 and P2 (rigid menu net item 1, vertices 0 and 8,
-- RotTrans by the hand's world matrix 0x800F4910), up = norm(M - P1) (P1 = vertex 81, near the bag's tip), forward =
-- norm(P0 - M); 0x80014A84(+0x60, +0x68, mode 0): x = norm(F x U), y = U, z = x x U. Monkey local y (feet) = U, so
-- the monkey hangs in the bag head first, feet at the hoop; local -z (its face) = F. MEASURED: +0x24 = the integer
-- midpoint exactly, +0x60 / +0x68 = F / U (within VectorNormalS rounding).
-- GAME DATA (entry 8 block 0 item 1, hand frame): the three points.
M.NET_P0 = {24, 116, -27}
M.NET_P1 = {-116, 149, 14}
M.NET_P2 = {24, 247, 27}

-- toWorld(p) -> {x, y, z} maps a hand-frame PSX point to GMod world (the drawn hand bone). Returns the copy's origin
-- and its axes in GMod world: fwd (monkey's face), left, up (head). C (PSX -> GMod) is a proper rotation, so the
-- cross products hold in either frame.
local function sub(a, b) return {a[1] - b[1], a[2] - b[2], a[3] - b[3]} end
local function cross(a, b) return {a[2] * b[3] - a[3] * b[2], a[3] * b[1] - a[1] * b[3], a[1] * b[2] - a[2] * b[1]} end
local function norm(a)
  local l = math.sqrt(a[1] * a[1] + a[2] * a[2] + a[3] * a[3])
  if l < 1e-9 then return {0, 0, 0} end
  return {a[1] / l, a[2] / l, a[3] / l}
end
M.cross, M.norm = cross, norm
function M.netFrame(toWorld)
  local p0, p1, p2 = toWorld(M.NET_P0), toWorld(M.NET_P1), toWorld(M.NET_P2)
  local mid = {(p0[1] + p2[1]) / 2, (p0[2] + p2[2]) / 2, (p0[3] + p2[3]) / 2}
  local U = norm(sub(mid, p1))                 -- PSX local +y (down, the feet)
  local F = norm(sub(p0, mid))
  local X = norm(cross(F, U))                  -- PSX local +x = the model's left in GMod (SMD x -> entity +y)
  local Z = cross(X, U)                        -- PSX local +z = the model's back
  return mid, {-Z[1], -Z[2], -Z[3]}, X, {-U[1], -U[2], -U[3]}
end

-- EXE 0x8007C02C: for C < 9 ScaleMatrix (rows: WORLD axes) by (c, 2 - c, c) (y = vertical) and RotMatrixY (left
-- multiply: about the WORLD vertical through the copy's origin) by 2c turns, c = ((C << 12) / 9) / 4096. Angle a
-- turns x toward PSX z = GMod +y: GMod yaw + a. Returns the 3x3 rows (GMod world) of S . Rz . [fwd left up].
function M.copyBasis(fwd, left, up, sxz, sy, turn)
  local a = (turn or 0) * 2 * pi
  local c, s = math.cos(a), math.sin(a)
  local cols = {fwd, left, up}
  local rows = {{}, {}, {}}
  for j = 1, 3 do
    local v = cols[j]
    local x, y = c * v[1] - s * v[2], s * v[1] + c * v[2]
    rows[1][j], rows[2][j], rows[3][j] = x * (sxz or 1), y * (sxz or 1), v[3] * (sy or 1)
  end
  return rows
end

-- GAME DATA (entry 8 +0x30AD8, EXE 0x8007BCB4 / 0x8007BEE0): the struggle is its own 9-frame keyed range, played +1
-- frame per tick and wrapped. MEASURED: frame 1 on the catch tick (k = 0), then 2 .. 8, 0, 1 ... (+0x5C).
M.STRUGGLE_FRAMES = 9
M.STRUGGLE_SEQ = "capture_struggle"           -- builder/apeexport.py CAPTURE_SET
function M.struggleFrame(k) return (k + 1) % M.STRUGGLE_FRAMES end
-- The sequence cycle (0..1 over the 9 frames) at fractional tick x (x = k exact: the vanilla frame).
function M.struggleCycle(x) return ((x + 1) % M.STRUGGLE_FRAMES) / M.STRUGGLE_FRAMES end

-- EXE 0x8007C1DC..0x8007C238 (table 0x800B2140): while C >= 9 six vertices of the drawn net go onto the copy's bones
-- (matrix k = bone k - 1: 16 / 17 = the hands, 6 = the head), at an offset in the bone's frame (PSX). Below 9 the net
-- is drawn plain. builder/gadgetmodels.py NET_CAPTURE_PINS has the same vertices (test_gadgetmodels checks).
M.PINS = {
  {bone = 15, vert = 74, off = {48, 0, 0}},
  {bone = 16, vert = 79, off = {48, 0, 0}},
  {bone = 5, vert = 83, off = {-32, 96, -32}},
  {bone = 5, vert = 86, off = {-32, 96, 32}},
  {bone = 5, vert = 82, off = {32, 96, -32}},
  {bone = 5, vert = 87, off = {32, 96, 32}},
}
M.PIN_UNTIL = 9               -- EXE 0x8007C1A0: C < 9 -> no pins
-- C (the vanilla countdown, 38 .. 1) drawn on tick k.
function M.countdown(k) return M.TICKS - k end
function M.pinsOn(k) return M.countdown(k) >= M.PIN_UNTIL and k >= 0 end
-- A PSX bone-frame offset as a GMod bone-frame offset (C = (x, z, -y), x 0.25).
function M.toGmodOffset(o) return {o[1] * 0.25, o[3] * 0.25, -o[2] * 0.25} end

-- ------------------------------------------------------------------ the capture camera
-- EXE 0x8004BC9C at C = 38: sound 82, x = x * 5 + 1 (the LCG 0x800AE8F0), mode = 2 | ((x >> 8) & 1); 0x8004BB68 makes a
-- type-4 rig (camera script) running script "monkey_get_r" (mode 2) or "monkey_get_l" (3) (bank *0x800E6920 /
-- *0x800E6928, GAME DATA) and cuts to it (block +0x30 = 0). Script ops (interpreter 0x8004C318, table 0x800A4D28):
--   10            target mode 0 (0x8004B8F4: Spike's feet + (0, -128, 0) + facing * a4 / 4096, y + a6)
--   13 300 0      a4 = 300 (target 300 in front of Spike), a6 = 0
--   26 1024 -800  eye = target + 1024 along (previous final eye - target) flat, y = target y - 800; yaw / dist kept
--   19 n deg dd dy  n ticks of motion 5 (0x8004CB7C): eye xz = target + (cos, sin)(yaw) * dist, then yaw += deg,
--                 dist += dd, eye y += dy (deg x 4096 / 360, truncated)
--   2             end: back to the previous rig (0x80047290)
-- MEASURED bit for bit (the same integer maths, 38 ticks, both directions): the eye per tick.
M.CAM = {
  AHEAD = 300, DROP = 128, DIST = 1024, UP = 800,
  r = {{12, -10, -36, 55}, {6, -12, -45, 18}, {12, -10, 22, -26}, {8, -6, 36, -10}},   -- mode 2 (rand & 1 = 0)
  l = {{12, 10, -36, 55}, {6, 12, -45, 18}, {12, 10, 22, -26}, {8, 6, 36, -10}},       -- mode 3
}
-- MEASURED timeline (tick k from the catch tick 0): k = 0 the follow view; k = 1 .. 38 the 38 motion ticks (the rig
-- starts the tick after the event); k = 39 the script ends (the view holds); k = 40 on: blend back to the follow
-- rig, mode 1 (EXE 0x80047FF0 / 0x80047024: b = 128, then b - 8 while b >= 48, else b x 7 / 8; final = (old b +
-- new (128 - b)) / 128 with old = the capture camera's last eye / target). MEASURED b: 120, 112 .. 48, 40, 35, 30, 26,
-- 22, 19, 16, 14, 12, 10, 8, 7, 6, 5, 4, 3, 2, 1, 0 (k = 40 .. 68).
M.CAM_FIRST = 1
M.CAM_HOLD = 39
M.BLEND_FIRST = 40
M.BLEND_START = 128
local function degToUnits(d) return trunc(d * 4096, 360) end
M.degToUnits = degToUnits

-- [helper/victorycam] VectorNormalSS (EXE 0x800301E0 -> 0x80030210), integer exact: s = x^2 + y^2 + z^2 (GTE SQR),
-- lz = leading zeros of s (LZCR) & ~1, t = s shifted to 64..255, f = table[t - 64] (0x800A9C14: floor(4096 sqrt(64 /
-- (i + 64))), checked against all 192 entries in RAM), result = (c x f) >> ((31 - lz) >> 1) (GPF, sf = 0).
local function lzc(s)
  local n = 0
  while s < 2 ^ 31 and n < 32 do s = s * 2; n = n + 1 end
  return n
end
local function normSS(x, y, z)
  local s = x * x + y * y + z * z
  if s <= 0 then return 0, 0, 0 end
  local lz = lzc(s)
  lz = lz - lz % 2
  local sh = floor((31 - lz) / 2)
  local t
  if lz >= 24 then t = s * 2 ^ (lz - 24) else t = floor(s / 2 ^ (24 - lz)) end
  local f = floor(4096 * math.sqrt(64 / t))
  return sra(x * f, sh), sra(y * f, sh), sra(z * f, sh)
end
M.normSS = normSS

-- ratan2 (EXE 0x800145D0) stand-in: its table (0x800B4430) is not a closed formula; float atan2 rounded (GUESS: +-1 of
-- 4096, under 1.3 PSX at the distances used here).
local function ratan2(y, x)
  if x == 0 and y == 0 then return 0 end
  return floor(atan2(y, x) * 4096 / (2 * pi) + 0.5)
end
M.ratan2 = ratan2

-- ------------------------------------------------------------------ the camera-script interpreter
-- [helper/victorycam] One interpreter for every camera script the port runs (EXE 0x8004C318, opcode table 0x800A4D28,
-- then the motion runner 0x8004CA70 in the same frame, motion table 0x800A4D90). A rig = one type-4 camera.
-- Each tick: if the count (+0x88) is 0 the interpreter runs ops until one sets a count (a "yield" op), then the motion
-- runner: count 0 = nothing; count > 0 = count - 1 and move; count -1 = forever. The target is recomputed every motion
-- tick (0x8004B8F4); after the motion, while the drift flag (0x800AF131) is on, target y + 3 and eye y - 6 (EXE
-- 0x8004CE2C: the eye is stored back, so the eye climbs 6 a tick; the target does not build up).
-- Ops (the ones the four scripts use; MEASURED bit for bit in the research copy, docs/capture.md, docs/victory.md):
--   2            end (0x80047290)                 7 n / 8 n   wait n ticks (motion 3), -1 = forever
--   10           target mode 0, a4 = a6 = 0       13 a4 a6    target a4 in front of Spike, y + a6
--   16 deg d dy  eye = T + (rcos, rsin)(ratan2(facing) + deg) x d, y = T.y + dy; yaw / dist kept
--   18 n v       n ticks of motion 7: eye += VectorNormalSS(T - eye) x v >> 12 (the direction taken once, here)
--   19 n deg dd dy  n ticks of motion 5 (orbit: eye xz = T + (cos, sin)(yaw) x dist, yaw += deg, dist += dd, y += dy)
--   22 c         command 0x8004BA0C: 2 = request 0x13 + cut to "stage_clear", 3 = sparkle 0x119 + rumble,
--                4 / 5 = drift flag on / off (here: c is reported to the caller; 4 / 5 set ctx.drift)
--   26 d dy      eye = T + d along (previous final eye - T) flat (VectorNormalSS), y = T.y + dy
-- GAME DATA (bank 0x80102800, RAM fossil_field_ram1.bin): the scripts' words.
M.SCRIPTS = {
  stage_clear = {10, 16, 0, 200, -20, 18, 3, -90, 22, 3, 18, 2, -80, 18, 1, -60, 18, 1, -50, 18, 1, -40, 18, 1, -30,
                 18, 2, -15, 18, 3, -8, 7, 30, 22, 4, 7, 220, 22, 5, 7, -1, 2},
  monkey_get_r = {10, 13, 300, 0, 26, 1024, -800, 19, 12, -10, -36, 55, 19, 6, -12, -45, 18, 19, 12, -10, 22, -26,
                  19, 8, -6, 36, -10, 2},
  monkey_get_l = {10, 13, 300, 0, 26, 1024, -800, 19, 12, 10, -36, 55, 19, 6, 12, -45, 18, 19, 12, 10, 22, -26,
                  19, 8, 6, 36, -10, 2},
  last_monkey_get = {10, 13, 100, 0, 18, 3, 10, 18, 3, 18, 18, 3, 25, 18, 3, 34, 18, 3, 40, 18, 3, 50, 18, 2, 60,
                     22, 2, 18, 4, 0, 2},
}
M.DRIFT_TGT, M.DRIFT_EYE = 3, -6          -- EXE 0x8004CE3C..0x8004CE50

local function v3(p) return {x = p.x, y = p.y, z = p.z} end

-- A new rig running script `name`; eye = the final eye shown when it is made (0x800470CC copies 0x800F45A8).
-- T = a fixed target (the capture: Spike frozen), else the target follows inp.P / inp.face every tick.
function M.rigNew(name, eye, T)
  local w = M.SCRIPTS[name]
  assert(w, "no camera script " .. tostring(name))
  return {name = name, w = w, pc = 1, n = 0, motion = 0, a4 = 0, a6 = 0, eye = v3(eye), fixedT = T and v3(T),
          yaw = 0, dist = 0, k = 0}
end

-- Target mode 0 (EXE 0x8004B8F4): Spike's feet + (0, -128, 0) + facing x a4 >> 12 (x / z), y + a6.
local function target(rig, inp)
  if rig.fixedT then return v3(rig.fixedT) end
  local P, f = inp.P, inp.face
  return {x = P.x + sra(f.x * rig.a4, 12), y = P.y - 128 + rig.a6, z = P.z + sra(f.z * rig.a4, 12)}
end
M.rigTarget = target

-- One tick of a rig. inp = {P = feet, face = {x, z} (4096), prevEye = the final eye of the previous tick}; ctx =
-- shared state {drift = bool} (vanilla: one global flag); ev = a list that gets the 22 commands run this tick.
-- Returns the rig's eye and target (PSX) after the tick, or nil once its script ended (op 2).
function M.rigTick(rig, inp, ctx, ev)
  inp, ctx = inp or {}, ctx or {}
  rig.k = rig.k + 1
  local w = rig.w
  while rig.n == 0 and not rig.over do
    local op = w[rig.pc]
    if op == 2 or op == nil then
      rig.over = true
    elseif op == 7 or op == 8 then
      rig.n, rig.motion = w[rig.pc + 1], 3; rig.pc = rig.pc + 2
    elseif op == 10 then
      rig.a4, rig.a6 = 0, 0; rig.pc = rig.pc + 1
    elseif op == 13 then
      rig.a4, rig.a6 = w[rig.pc + 1], w[rig.pc + 2]; rig.pc = rig.pc + 3
    elseif op == 16 then
      local T, d = target(rig, inp), w[rig.pc + 2]
      local a = (ratan2(inp.face.z, inp.face.x) + degToUnits(w[rig.pc + 1]) + 4096) % 4096
      rig.yaw, rig.dist = a, d
      rig.eye = {x = T.x + sra(rcos(a) * d, 12), y = T.y + w[rig.pc + 3], z = T.z + sra(rsin(a) * d, 12)}
      rig.tgt = T
      rig.pc = rig.pc + 4
    elseif op == 18 then
      local T, v = target(rig, inp), w[rig.pc + 2]
      local e = rig.eye
      local x, y, z = normSS(T.x - e.x, T.y - e.y, T.z - e.z)
      rig.vel = {x = sra(x * v, 12), y = sra(y * v, 12), z = sra(z * v, 12)}
      rig.n, rig.motion = w[rig.pc + 1], 7; rig.pc = rig.pc + 3
    elseif op == 19 then
      rig.n, rig.motion = w[rig.pc + 1], 5
      rig.dyaw, rig.dd, rig.dy = degToUnits(w[rig.pc + 2]), w[rig.pc + 3], w[rig.pc + 4]
      rig.pc = rig.pc + 5
    elseif op == 22 then
      local c = w[rig.pc + 1]
      if c == 4 then ctx.drift = true elseif c == 5 then ctx.drift = false end
      if ev then ev[#ev + 1] = c end
      rig.pc = rig.pc + 2
    elseif op == 26 then
      local T, d = target(rig, inp), w[rig.pc + 1]
      local pe = inp.prevEye or rig.eye
      local nx, _, nz = normSS(pe.x - T.x, 0, pe.z - T.z)
      if nx == 0 and nz == 0 then nx = 4096 end
      rig.yaw, rig.dist = ratan2(nz, nx) % 4096, d
      rig.eye = {x = T.x + sra(nx * d, 12), y = T.y + w[rig.pc + 2], z = T.z + sra(nz * d, 12)}
      rig.tgt = T
      rig.pc = rig.pc + 3
    else
      error("camera script op " .. tostring(op) .. " not ported")
    end
  end
  if rig.over then return nil end
  -- the motion runner (0x8004CA70)
  if rig.n > 0 then rig.n = rig.n - 1 end
  local T = target(rig, inp)
  local e = v3(rig.eye)
  if rig.motion == 5 then
    e.x = T.x + sra(rcos(rig.yaw) * rig.dist, 12)
    e.z = T.z + sra(rsin(rig.yaw) * rig.dist, 12)
    rig.yaw = (rig.yaw + rig.dyaw + 4096) % 4096
    e.y = e.y + rig.dy
    rig.dist = rig.dist + rig.dd
  elseif rig.motion == 7 then
    e.x, e.y, e.z = e.x + rig.vel.x, e.y + rig.vel.y, e.z + rig.vel.z
  end
  if ctx.drift then T.y = T.y + M.DRIFT_TGT; e.y = e.y + M.DRIFT_EYE end
  rig.eye, rig.tgt = e, T
  return v3(e), v3(T)
end

-- ------------------------------------------------------------------ the capture camera on the interpreter
function M.camTarget(P, face)
  return {x = P.x + sra(face.x * M.CAM.AHEAD, 12), y = P.y - M.CAM.DROP, z = P.z + sra(face.z * M.CAM.AHEAD, 12)}
end
-- A capture camera. dir "r" / "l"; prevEye = the final eye on the catch tick (PSX); P / face as camTarget (or the
-- target T itself). Spike is frozen for the whole script, so the target is fixed at the start.
function M.camNew(dir, prevEye, P, face, T)
  T = T or M.camTarget(P, face)
  local cs = M.rigNew((dir == "l") and "monkey_get_l" or "monkey_get_r", prevEye, T)
  cs.dir, cs.prevEye, cs.T = (dir == "l") and "l" or "r", v3(prevEye), v3(T)
  return cs
end
-- One tick (the first call = tick k = 1). Returns eye, target (PSX), or nil once the script is over (k = 39).
function M.camStep(cs)
  return M.rigTick(cs, {prevEye = cs.prevEye}, cs.ctx or {}, nil)
end

-- ------------------------------------------------------------------ the victory cameras
-- [helper/victorycam] MEASURED (research copy, Fossil Field slot 7, two real last catches, 2026-12-14,
-- tests/lua/data_victorycam_traces.lua; vanilla tick V from 0x8004BBF0 = the afterimage / warp sounds = capture tick 37):
--   V 0      0x8004BBF0 makes "last_monkey_get" (slot 4) and cuts to it; it is not run this frame (made after the camera
--            update). The capture rig keeps its last motion but is no longer shown (no blend back).
--   V 1..20  last_monkey_get: target Spike + 100 ahead, the eye moves toward it 10, 18, 25, 34, 40, 50 (3 ticks each),
--            60 (2 ticks): 651 units in 20 ticks, from the view shown on V 0 (the capture camera's or the follow's).
--   V 21     its 22 2: the pose (mode 9, anim 72 frame 1090, the pedestal move) and "stage_clear" in slot 5, run in the
--            same frame (its slot is after slot 4) and shown at once (a cut): eye 200 in front of Spike, 20 above the
--            target, then 18 n v pulls it back 664 in 14 ticks (V 21..34); 7 30 (V 35..64); 22 4 (drift on, V 65) and
--            7 220: the eye climbs 6 a tick for 220 ticks (1320 PSX) while the target follows Spike (his exit jump);
--            22 5 (V 285) and 7 -1: held for good. A second stage_clear rig (slot 3, one tick behind, never active) runs
--            too; it is not shown.
-- Port tick v (core/victory.lua: v 0 = the warp sounds, v 20 = the pose): the camera is lined up on the pose: v = V - 1.
-- So last_monkey_get runs v 0..19 from the view shown on v -1, stage_clear from v 20 (CHOICE: the port's sounds come
-- 20 ticks before the pose, vanilla's 21; the camera keeps the pose tick).
M.VIC_FIRST, M.VIC_SECOND = "last_monkey_get", "stage_clear"
function M.victoryNew(prevEye)
  return {rig = M.rigNew(M.VIC_FIRST, prevEye), ctx = {drift = false}, v = -1, last = {eye = v3(prevEye)}}
end
-- One tick (the first call = port tick v 0). inp = {P = Spike's feet, face = {x, z}}. Returns {eye, tgt} to show.
function M.victoryTick(st, inp)
  st.v = st.v + 1
  local ev = {}
  local e, t = M.rigTick(st.rig, inp, st.ctx, ev)
  for _, c in ipairs(ev) do
    if c == 2 and not st.second then                    -- request 0x13: stage_clear, a cut, run in the same frame
      st.second = true
      st.rig = M.rigNew(M.VIC_SECOND, st.last.eye)
      e, t = M.rigTick(st.rig, inp, st.ctx, nil)
      st.cut = st.v
    end
  end
  if not e then return st.last end                       -- (stage_clear never ends: 7 -1)
  st.last = {eye = e, tgt = t}
  return st.last
end

-- Blend mode 1 (EXE 0x800480AC): applied after the step, so the first blended tick uses 120.
function M.blendNew(eye, tgt)
  return {b = M.BLEND_START, eye = {x = eye.x, y = eye.y, z = eye.z}, tgt = {x = tgt.x, y = tgt.y, z = tgt.z}}
end
function M.blendStep(bl)
  if bl.b >= 48 then bl.b = bl.b - 8 else bl.b = trunc(bl.b * 7, 8) end
  return bl
end
local function mix(old, new, b)
  return {x = trunc(old.x * b + new.x * (128 - b), 128), y = trunc(old.y * b + new.y * (128 - b), 128),
          z = trunc(old.z * b + new.z * (128 - b), 128)}
end
function M.blendApply(bl, eye, tgt)
  if not bl or bl.b <= 0 then return eye, tgt end
  return mix(bl.eye, eye, bl.b), mix(bl.tgt, tgt, bl.b)
end

-- The whole view machine for one player's camera. view = {eye, tgt} of the follow rig this tick (PSX). Returns the
-- view to show. st = {cs, last, bl} kept by the caller; st.done = true when the follow view is back for good.
function M.viewTick(st, follow)
  if st.done then return follow end
  if not st.bl then
    local e, t = M.camStep(st.cs)
    if e then st.last = {eye = e, tgt = t}; return {eye = e, tgt = t} end
    if not st.held then st.held = true; return st.last end        -- k = 39: the script ends, the view holds
    st.bl = M.blendNew(st.last.eye, st.last.tgt)                  -- k = 40: blend back
  end
  M.blendStep(st.bl)
  local e, t = M.blendApply(st.bl, follow.eye, follow.tgt)
  if st.bl.b <= 0 then st.done = true end
  return {eye = e, tgt = t}
end
-- The direction from the server's 0 / 1 (vanilla rand & 1: 0 = mode 2 "r", 1 = mode 3 "l").
function M.dirOf(bit1) return (bit1 == 1) and "l" or "r" end

return M
