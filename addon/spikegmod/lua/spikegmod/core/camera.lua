-- Vanilla Ape Escape camera, pure Lua (no GMod API): the follow camera 0x800495F4 ported tick for tick, plus the L2
-- look mode and the rig blend 0x80047FF0. Everything is in PSX units and integers: world units (y points DOWN),
-- angles 4096 = 360 deg, 1 tick = 1/30 s. The GMod glue (spikegmod/camera.lua) converts (GMod = PSX x 0.25).
--
-- Origin tags (docs/ROADMAP.md): EXE = read from the game's code (address given), MEASURED = research copy runs
-- (research/NOTES.md "Camera (vanilla)", logs wt/camerastudy-scratch/*.json), GUESS = not checked against the game.
-- Integer rules copied from the MIPS code: "trunc" = C division (toward zero, the bgez/addiu/sra idiom), "sra" =
-- arithmetic shift (floor). The trig/sqrt helpers are float stand-ins for the game's table/GTE routines (rsin, rcos,
-- ratan2, SquareRoot0, VectorNormalS): same scale, may differ by a unit (GUESS on their exact rounding).
--
-- Not ported (not needed in the sandbox or depends on things GMod has no equivalent for), each noted where it sits:
-- level/event overrides of the rig parameters, Spike states 0x40/0x50/0x80 (swim/fall/crawl? GUESS what they are),
-- water mode 10, the 0x800EC33E == 0x2D special, level hook 0x8004AF78, the y <= 0 world clamps (absolute PSX
-- heights), and the right-stick camera mode of 0x800E6908 == 1.
local M = {}

local floor, sqrt, pi = math.floor, math.sqrt, math.pi
local atan2 = math.atan2 or math.atan

-- ------------------------------------------------------------------------------------------------ constants
M.TICK = 1 / 30           -- MEASURED: logic counter u32 0x800EC350 +1 per tick at 30 Hz
M.PREF_DIST = 1120        -- EXE 0x800493D4 / rig+4 = 0x460: preferred horizontal distance
M.EYE_H = -370            -- EXE rig+6 = -0x172: eye height parameter
M.TGT_H = -110            -- EXE rig+8 = -0x6E: target height parameter
M.H_BIAS = -128           -- EXE 0x80049FFC / 0x8004A224: both heights use (param - 0x80) from the feet
M.BAND = 256              -- EXE 0x80049A4C: dist kept within pref +- 0x100
M.STILL_TICKS = 18        -- EXE 0x800498B8 (0x12): still ticks before the recenter starts
M.RECENTER_MAX = 48       -- EXE 0x80049908 (0x30): recenter acceleration cap
M.FACES_CAMERA = 3900     -- EXE 0xF3C: facing . (to camera) >= this (~18 deg) = Spike faces the camera
M.RUNS_AWAY = -3999       -- EXE 0x80049804 (addiu 0xF9F / sltiu 0x1EDB): lower end of the "moving" swing range
M.TURN_SLOW = 1600        -- EXE 0x80049828 (0x640): |turn per tick| below this counts as running straight
M.STICK_MOVING = 101      -- EXE 0x80048E?? (sltiu 0x65 on 0x800E54A0): stick magnitude that counts as moving
M.DPAD_YAW = 34           -- EXE 0x8004923C (0x22); MEASURED 2.99 deg/tick
M.DPAD_Y = 48             -- EXE 0x8004923C (0x30); MEASURED 48 units/tick
M.DPAD_TOP = 1028         -- EXE 0x80049330 (0x404): highest eye (above the feet) the D-pad drives to
M.DPAD_BOTTOM = 256       -- EXE 0x80049384 (0x100): lowest eye (below the feet) the D-pad drives to
M.L1_TICKS = 24           -- MEASURED (+0x32 = 24 after L1); EXE 0x80049B00 counts it down
M.L1_PULL = 128           -- EXE 0x800499E4 (0x80): L1 eases dist to pref - 0x80
M.BLOCK_SHRINK = 48       -- EXE 0x8004A2C0 (0x30) per tick
M.BLOCK_MIN = 384         -- EXE 0x8004A2C8 (0x180)
M.BLOCK_TICKS = 5         -- EXE 0x8004A2AC: shrink once the blocked count reaches 5. The probe runs twice per
                          -- blocked tick, so that is the 3rd blocked tick in a row
M.BLOCK_HOLD = 6          -- EXE 0x800491D0: "recently blocked" timer
M.CLEAR_TICKS = 13        -- EXE 0x8004A398 (0xD): clear ticks before the preferred distance recovers
M.SIDE_PULL = 600         -- EXE 0x80049EBC (0x258): side-probe case pulls dist toward this
-- Spike's state overrides (helper/react). inp.class = Spike +0x70 >> 4 (posture class of the range table, core/
-- movement.lua M.CLASS); inp.deep = under water below surface + 256 (0x8006B9F8).
M.CRAWL_EYE_H = -220      -- EXE 0x80049710: class 8 (crawl): eye height parameter -0xDC
M.CRAWL_PREF = 620        -- EXE 0x80049718: class 8: preferred distance 0x26C (L1 pull skipped, 0x800499C8)
M.DEEP_PREF = 660         -- EXE 0x80049760: deep water: preferred distance 0x294; target param vy << 5, eye -(vy << 3)
M.CLASS_AIR = 4           -- EXE 0x8004A14C / 0x8004A5D4 / 0x8004A7D8: class 4 (jump): no pull-in, target y 1/32, eye y 1/64
M.KICK_CLASSES = {[2] = true, [3] = true, [10] = true}   -- EXE 0x80049F04: step kick in classes 2 / 3 / 10 (or anim 6)
-- helper/flyer: posture class 5 (+0x70 & 0xF0 = 0x50: Sky Flyer anims 131 / 132 only, range flags of set e8_7). The
-- follow camera tests it at three places (EXE, the only 0x50 compares in 0x800495F4): while Spike sinks (vy > 0)
-- the desired target goes vy << 6 lower (0x8004A0FC) and the desired eye vy << 6 higher (0x8004A448); the "near the
-- top of the screen going up" kick starts at screen y < 0x30 instead of 0x20 (0x8004A65C).
M.CLASS_FLY = 5
M.FLY_SINK_SHIFT = 64     -- EXE 0x8004A110 / 0x8004A464: sll 6
M.FLY_TOP_Y = 0x30        -- EXE 0x8004A664
-- Camera shake 0x80048A00(kind) (state 0x800E6950, LCG 0x800AE8F0 v = v * 5 + 1): ticks, x/z mask-bias, y step
M.SHAKE = {[0] = {10, 3, 2, 8, 4}, [1] = {11, 7, 4, 16, 8}, [2] = {12, 15, 8, 32, 16}}
M.EYE_MAX = 1024          -- EXE 0x80049040 (0x400): eye at most this far above the feet (near ground)
M.GROUND_GAP = 128        -- EXE 0x80048FF8 (0x80): eye kept this far above the ground under it
M.PAUSE_TOWARD = 5        -- EXE 0x80049E70: recenter pause when running at the camera into terrain
M.PAUSE_SIDE = 8          -- EXE 0x80049EA8
-- Projection used by two falling rules (Spike's screen y): MEASURED gte H = 328, OFY = 120, lens y 3040/4096.
M.PROJ_H, M.PROJ_OFY, M.LENS_Y = 328, 120, 3040 / 4096

-- L2 look mode. helper/sling (2026-12-10) read its code: the look path of the camera tick 0x8004AC84 (control
-- +6 = 2), EXE 0x8004AD1C..0x8004AED0. Per tick: Spike's facing turns by trunc(stick x / 4) (D-pad +-0x18); desired
-- target = Spike + facing / 2 (2048 ahead), desired target y = current target y + 2 * stick y (D-pad +-0x100),
-- clamped to eye - 0xABC .. eye + 0x734; then 0x80047558(rig, 4, 3, 4) eases the target: x, z = (3 old + desired) / 4,
-- y = (2 old + desired) / 3 (integer division, toward zero); eye likewise (0x80047464), fixed while Spike stands.
-- stick = the pad block's +0xA2 / +0xA3 (signed, y up): the left stick after the gesture engine's dead-zone mapping
-- (helper/controls, EXE 0x800140A8 copies the newest ring entry, unit * m, to +0xA0), full tilt 127 (gives the
-- measured 31 and 84). Rates are proportional to the processed value (raw half tilt 64 = m 13: slow).
-- The old measured limits were not limits: l2e ended still moving up, l2f (-764) had no stick input; l2d's approach
-- to 1838 (1560, 1754, 1804, 1838) is exactly this easing into the 0x734 clamp.
M.LOOK = {
  EYE_UP = 200,           -- MEASURED + EXE 0x8004AEA0 (feet - 0xC8)
  EYE_UP_CROUCH = 120,    -- EXE 0x8004AD38: posture class 8 (crouch / crawl) adds 0x50 (helper/controls: done)
  AHEAD = 2048,           -- MEASURED + EXE (facing 4096 / 2)
  START_TY = -100,        -- MEASURED: target starts 100 above the eye (2.8 deg up)
  STICK_MAX = 127,        -- full tilt of +0xA2 / +0xA3 (GUESS 127: yaw 127/4 = 31 MEASURED, pitch 2*127/3 = 84.7 ~ 84)
  YAW_DIV = 4,            -- EXE 0x8004AD5C: trunc(stick x / 4) = 31 units = 2.72 deg/tick at full tilt (MEASURED 2.73)
  PITCH_MUL = 2,          -- EXE 0x8004AE0C: desired target y += 2 * stick y
  TY_MAX = 0x734,         -- EXE 0x8004AE48: 1844 below the eye = 42.0 deg down (l2d approached 1838)
  TY_MIN = -0xABC,        -- EXE 0x8004AE74: 2748 above the eye = 53.3 deg up
  EASE_XZ = 4,            -- EXE 0x80047558 a1 / a3
  EASE_Y = 3,             -- EXE 0x80047558 a2
  -- helper/sling, EXE 0x8004AE34..0x8004AE88 (look path of the camera tick 0x8004AC84): target y is clamped to
  -- eye + 0x734 (1844, matches TY_MAX) in plain look mode and to eye + 0x400 in the slingback's L2 targeting
  -- (control block 0x800E68D0 +0x46 = 1, set by 0x8004B4B8 when L2 is pressed holding gadget 3). Upper clamp in the
  -- EXE: eye - 0xABC (2748, 53 deg up) for both; TY_MIN above is what was measured (not changed here).
  TY_MAX_SLING = 0x400,   -- EXE: 26.6 deg down at most while targeting with the slingback
}
M.BLEND_START = 96        -- MEASURED: control +0x30 = 96 on the L2 switch
-- EXE 0x80047FF0: final = (old * b + new * (128 - b)) / 128, b = b * 3 / 4 each tick in blend mode 2 (the L2 switch
-- matched mode 2: 96 -> 72 -> 54 -> 40). Leaving look mode uses the same: GUESS (only "~12 ticks" was seen).

-- ------------------------------------------------------------------------------------------------ integer helpers
local function trunc(a, b)
  local q = a / b
  if q >= 0 then return floor(q) end
  return -floor(-q)
end
local function sra(a, n) return floor(a / 2 ^ n) end
local function mod4096(a) return a % 4096 end
local function signed(a)  -- EXE idiom (0x80048E18, 0x80049B14): wrap into (-2048, 2048]
  a = a % 4096
  if a > 2048 then a = a - 4096 end
  return a
end
local function rcos(a) return floor(4096 * math.cos(a * 2 * pi / 4096) + 0.5) end
local function rsin(a) return floor(4096 * math.sin(a * 2 * pi / 4096) + 0.5) end
local function ratan2(y, x) return floor(atan2(y, x) * 4096 / (2 * pi) + 0.5) end   -- 0x80046340(x, y)
-- 0x800303C0 = libgte SquareRoot0: leading-zero count, a 192-entry table indexed by the top bits, shift back.
-- The table is floor(sqrt(i) * 512) for i = 64..255 (checked against the game's copy at 0x800AE5C0, all 192 equal),
-- so it is rebuilt here, not copied. Exact port: sqrt(720801) = 846, not 849 (MEASURED rest dist 846).
local SQRT_T = {}
for i = 64, 255 do SQRT_T[i] = floor(sqrt(i) * 512) end
local function isqrt(n)
  if n <= 0 then return 0 end
  local hi, v = 0, n
  while v >= 2 do v = floor(v / 2); hi = hi + 1 end
  local lzc = 31 - hi
  local t2 = lzc - lzc % 2
  local t1 = floor((31 - t2) / 2)
  local t4
  if t2 >= 24 then t4 = n * 2 ^ (t2 - 24) else t4 = floor(n / 2 ^ (24 - t2)) end
  return floor(SQRT_T[t4] * 2 ^ t1 / 4096)
end
local function normS(x, z)                                                          -- 0x800301E0 (y = 0)
  local l2 = x * x + z * z
  if l2 == 0 then return 0, 0, 0 end
  local l = sqrt(l2)
  return trunc(x * 4096, l), trunc(z * 4096, l), l2
end
local function clamp(v, lo, hi) if v < lo then return lo elseif v > hi then return hi end return v end
local function inc(v) if v < 255 then return v + 1 end return v end   -- u8 saturating counters (sltiu 0xff)

M.trunc, M.sra, M.signed, M.rcos, M.rsin, M.ratan2, M.isqrt = trunc, sra, signed, rcos, rsin, ratan2, isqrt

-- Angle (4096 units) of the direction from target to eye that is "behind" Spike: EXE 0x80048DD0 = ratan2 of the
-- negated facing.
function M.behind(face) return ratan2(-face.z, -face.x) end

-- ------------------------------------------------------------------------------------------------ follow camera
-- inp: pos {x,y,z} Spike's feet (the focus, scratch 0x10/0x1A/0x14); face {x,z} facing, 4096 = unit (obj+0x60);
--      vel {x,y,z} per tick (scratch 0x68..0x70); stick 0..128 left-stick magnitude (0x800E54A0); stickx -128..127
--      (0x800E5320+0xA2); left/right/up/down D-pad; grounded = Spike in a walk/run state (0x20/0x30/0xA0: GUESS
--      which GMod states map there); orbit = extra yaw this tick (NOT vanilla: the optional mouse orbit).
-- MEASURED (dead-band check): with this focus the rest pose lands on the logged target 31 units "ahead" and 223 up.

-- EXE 0x800493D4: init.
function M.new(inp)
  local P, F = inp.pos, inp.face
  local base = M.behind(F)
  return {
    first = true,                                            -- rig+0x33: snap on the first tick
    eye = {x = P.x - sra(F.x, 1), y = P.y + M.EYE_H, z = P.z - sra(F.z, 1)},
    tgt = {x = P.x + sra(F.x, 2), y = P.y + M.TGT_H, z = P.z + sra(F.z, 2)},
    dist = M.PREF_DIST, pref = M.PREF_DIST, yaw = base, yawPrev = base, base = base, off = 0,
    still = 0, mov = 0, l1 = 0, pause = 0, blk = 0, blkN = 0, clrN = 0,
    rotRate = 0, yRate = 0, eyeKick = 0, tgtKick = 0, l1Cur = base, l1Goal = base,
    turn = 0, pface = {x = F.x, z = F.z}, last = {x = P.x, y = P.y, z = P.z}, toCam = 0,
  }
end

-- L1: recenter behind Spike. The handler itself was not disassembled: the follow code (0x80049AF0) eases yaw from
-- rig+0x70 to rig+0x74 while +0x32 counts down from 24; that the goal is "behind Spike" is MEASURED.
function M.recenter(st)
  st.l1 = M.L1_TICKS
  st.l1Cur = mod4096(st.yaw)
  st.l1Goal = mod4096(st.base)
end

-- Spike's screen y of the point 128 above his feet (EXE 0x8004965C..0x800496A4 via RotTransPers); float GUESS
-- rounding. Only compared with 32/48 and 209.
local function screenY(st, P)
  local e, t = st.eye, st.tgt
  local fx, fy, fz = t.x - e.x, t.y - e.y, t.z - e.z
  local fl = sqrt(fx * fx + fy * fy + fz * fz)
  if fl == 0 then return M.PROJ_OFY end
  fx, fy, fz = fx / fl, fy / fl, fz / fl
  local px, py, pz = P.x - e.x, P.y + M.H_BIAS - e.y, P.z - e.z
  local depth = px * fx + py * fy + pz * fz
  if depth <= 1 then return M.PROJ_OFY end
  -- "down" axis of a roll-free look-at: world down (0,1,0) minus its forward part, normalised
  local dx, dy, dz = -fy * fx, 1 - fy * fy, -fy * fz
  local dl = sqrt(dx * dx + dy * dy + dz * dz)
  if dl == 0 then return M.PROJ_OFY end
  local down = (px * dx + py * dy + pz * dz) / dl
  return M.PROJ_OFY + M.PROJ_H * M.LENS_Y * down / depth
end

-- world (optional): ground(x, y, z) -> ground y under/at that point (terrain probe 0x80043400; y down, so a smaller
-- value = higher ground), blocked(tgt, eyeWanted) -> true when the eye can't go there (replaces the terrain probe
-- 0x8004906C in GMod: hull trace, see spikegmod/camera.lua).
function M.step(st, inp, world)
  world = world or {}
  local ground, blocked = world.ground, world.blocked
  local P, F, V = inp.pos, inp.face, inp.vel or {x = 0, y = 0, z = 0}
  local stick = inp.stick or 0
  local eye, tgt = st.eye, st.tgt
  local tH, eH, pref = M.TGT_H, M.EYE_H, st.pref           -- 0x800496A8: t1, t2, s0 (no level overrides)
  local class = inp.class
  if class == 8 then eH, pref = M.CRAWL_EYE_H, M.CRAWL_PREF end               -- 0x800496FC
  if inp.deep then                                                           -- 0x8004974C (after the crawl check)
    local vy = (inp.vel and inp.vel.y) or 0
    pref, tH, eH = M.DEEP_PREF, vy * 32, -(vy * 8)
  end
  local air = class == M.CLASS_AIR

  -- 0x80048DD0: "behind" yaw, offset, turn rate, moving/still counters
  st.base = M.behind(F)
  st.off = signed(st.yaw - st.base)
  local ux, uz = normS(P.x - eye.x, P.z - eye.z)            -- 0x80047360 (scratch 0x78)
  st.toCam = trunc(-(F.x * ux + F.z * uz), 4096)
  if stick >= M.STICK_MOVING then st.mov = inc(st.mov) else st.mov = 0 end
  -- [s12] inp.spin: a club spin is running (right stick circled). MEASURED (docs/capture.md): vanilla zeroes the still
  -- counter on every spin tick with the left stick idle (EXE 0x80048EF8: pad word 0x800E54A0 != 0; GUESS: that word
  -- sees the right stick too), so the camera does not chase his spinning facing.
  if stick == 0 and not inp.spin and P.x == st.last.x and P.y == st.last.y and P.z == st.last.z then
    st.still = inc(st.still)
  else
    st.still = 0
  end
  st.turn = sra(F.z * st.pface.x - F.x * st.pface.z, 12)
  st.pface = {x = F.x, z = F.z}

  -- 0x8004923C: D-pad (gate 0x8005DC78 assumed open: normal play)
  st.rotRate = 0
  if st.pause == 0 and st.l1 == 0 then
    local r = 0
    if inp.right then r = M.DPAD_YAW elseif inp.left then r = -M.DPAD_YAW end
    if r ~= 0 then st.rotRate = r; st.still = 0; st.clrN = 0 end
  end
  st.yRate = 0
  if inp.up then
    st.yRate = -M.DPAD_Y
    if eye.y - M.DPAD_Y < P.y - M.DPAD_TOP then st.yRate = (P.y - M.DPAD_TOP) - eye.y end
  end
  if inp.down then
    st.yRate = M.DPAD_Y
    if P.y + M.DPAD_BOTTOM < eye.y + M.DPAD_Y then st.yRate = P.y + M.DPAD_BOTTOM - eye.y end
  end
  -- NOT vanilla: optional mouse orbit, applied like a D-pad turn (so the recenter waits as after the D-pad)
  if inp.orbit and inp.orbit ~= 0 then st.rotRate = st.rotRate + inp.orbit; st.still = 0; st.clrN = 0 end

  -- 0x80049800: swing behind Spike while he runs (not straight at / away from the camera, not turning fast)
  if st.toCam >= M.RUNS_AWAY and st.toCam < M.FACES_CAMERA and math.abs(st.turn) < M.TURN_SLOW
      and st.mov ~= 0 and st.l1 == 0 then
    st.off = trunc(st.off * 63, 64)
  end
  -- helper/rccar: the RC car camera (rig +0x80, EXE 0x80049878): its own decay instead of the still recenter
  if (inp.rcA or 0) > 0 then
    local a = math.min(inp.rcA, 48)
    st.off = trunc(st.off * (64 - a), 65 - a)
  -- 0x800498B0: accelerating recenter after 18 still ticks, unless Spike faces the camera
  elseif st.still >= M.STILL_TICKS and st.toCam < M.FACES_CAMERA then
    local a = clamp(st.still - M.STILL_TICKS, 1, M.RECENTER_MAX)
    st.off = trunc(st.off * (64 - a), 65 - a)
  end
  -- 0x80049968: recenter pause
  if st.pause ~= 0 then
    st.pause = st.pause - 1
    st.off = trunc(st.off * 15, 16)
    if math.abs(st.off) < 11 then st.pause = 0 end
  end
  -- 0x800499B8: distance (L1 eases it to pref - 128; otherwise only pushed back into the band)
  if st.l1 ~= 0 and class ~= 8 then
    st.dist = trunc(st.dist - M.L1_PULL + pref, 2)
  else
    if pref + M.BAND < st.dist then st.dist = trunc(3 * st.dist + M.BAND + pref, 4) end
    if st.dist < pref - M.BAND then st.dist = trunc(3 * st.dist - M.BAND + pref, 4) end
  end
  -- 0x80049AC4: yaw
  st.yaw = mod4096(st.base + st.off + st.rotRate)
  if st.l1 ~= 0 then
    st.l1 = st.l1 - 1
    local a = trunc(signed(st.l1Cur - st.l1Goal) * 7, 8)
    if math.abs(a) < 11 then st.l1 = 0 end
    st.l1Cur = mod4096(st.l1Goal + a)
    st.yaw = st.l1Cur
  end

  -- 0x80049BA0: side probe (stick pushed sideways while Spike does not face the camera): terrain beside him
  local sideBlocked = false
  if ground and st.toCam < 1000 and math.abs(inp.stickx or 0) >= 0x33
      and math.abs(P.y - eye.y) < 0x800 then   -- scratch 0x2C taken as the feet y: GUESS
    local vx, vz = normS(eye.x - P.x, eye.z - P.z)
    local px, pz
    if (inp.stickx or 0) > 0 then px, pz = -vz, vx else px, pz = vz, -vx end
    local x, y, z = P.x + trunc(px, 12), P.y - 0x80, P.z + trunc(pz, 12)
    local sx, sy, sz = trunc(eye.x - P.x, 4), trunc(eye.y - (P.y - 0x80), 4), trunc(eye.z - P.z, 4)
    for _ = 1, 3 do
      local h = ground(x, y, z)
      if h and h < y - 0xC0 then sideBlocked = true; break end
      x, y, z = x + sx, y + sy, z + sz
    end
  end
  -- 0x80049D9C: running at the camera with terrain right behind the eye: pause the recenter
  if ground and st.toCam >= 2001 and st.mov ~= 0 then
    local vx, vz = normS(P.x - eye.x, P.z - eye.z)
    local h = ground(eye.x - trunc(vx, 32), eye.y, eye.z - trunc(vz, 32))
    if h and h < eye.y then st.pause = M.PAUSE_TOWARD; st.blkN = 0; st.blk = 0; st.clrN = 255 end
  end
  if sideBlocked then
    if st.toCam < 0xDAC then
      st.pause = M.PAUSE_SIDE; st.blkN = 0; st.blk = 0
      st.dist = math.max(st.dist - M.SIDE_PULL, 0)
      st.dist = trunc(st.dist * 7, 8) + M.SIDE_PULL
    end
  else
    -- 0x80049F04: small steps while walking: kick the eye/target heights (states 0x20/0x30/0xA0 = grounded GUESS)
    local dy = P.y - st.last.y
    local kick = inp.grounded
    if class ~= nil then kick = M.KICK_CLASSES[class] == true end
    if dy ~= 0 and math.abs(dy) < 0x60 and kick then
      local a = dy
      if st.toCam > 0 and dy < 0 then a = -dy * 4 end
      st.eyeKick = trunc(-a, 2)
      st.tgtKick = trunc(a, 3)
    end
  end

  -- 0x80049FD8: desired target = focus + facing lead + velocity lead (speed capped at 32)
  local r = math.min(isqrt(V.x * V.x + V.z * V.z), 32)
  local leadX, leadZ = trunc(trunc(F.x, 16) * r, 32), trunc(trunc(F.z, 16) * r, 32)
  local want = {x = P.x + leadX + V.x * r, y = P.y + tH + M.H_BIAS, z = P.z + leadZ + V.z * r}
  local flySink = class == M.CLASS_FLY and (V.y or 0) > 0 and (V.y or 0) * M.FLY_SINK_SHIFT or 0   -- helper/flyer
  want.y = want.y + flySink                                                                       -- 0x8004A0FC
  -- 0x8004A124: falling fast with Spike low on screen and facing away: pull in
  local sy = screenY(st, P)
  if not air and sy >= 209 and (V.y or 0) > 32 and st.toCam < 0 then
    st.dist = math.max(trunc(st.dist * 7, 8), 0x200)
  end

  -- 0x8004A1D8: desired eye from the current (not yet moved) target
  local wantEye = {x = tgt.x + sra(rcos(st.yaw) * st.dist, 12), y = P.y + eH + M.H_BIAS,
                   z = tgt.z + sra(rsin(st.yaw) * st.dist, 12)}

  -- 0x8004A274: blocked eye (vanilla: terrain probes 0x8004906C; here world.blocked)
  local function probe(second)
    if blocked and blocked(tgt, wantEye) then
      if second and st.pause == 0 then st.yaw = st.yawPrev end
      st.clrN = 0
      st.blkN = inc(st.blkN)
      st.blk = M.BLOCK_HOLD
    else
      if st.blk == 0 then st.blkN = 0 end
      if st.still == 0 then st.clrN = inc(st.clrN) end
    end
  end
  if st.blk ~= 0 then st.blk = st.blk - 1 end
  probe(false)
  if st.blk ~= 0 then
    if st.blkN >= M.BLOCK_TICKS then
      st.dist = st.dist - M.BLOCK_SHRINK
      if st.dist < M.BLOCK_MIN then
        st.dist = M.BLOCK_MIN
        if eye.y < P.y - 0x60 then st.eyeKick = 8 end
      end
      st.pref = st.dist
    end
    wantEye.x = tgt.x + sra(rcos(st.yaw) * st.dist, 12)
    wantEye.z = tgt.z + sra(rsin(st.yaw) * st.dist, 12)
    probe(true)
  end
  -- 0x8004A36C: recover the preferred distance after 13 clear ticks
  if st.pause == 0 and st.pref < M.PREF_DIST and st.clrN >= M.CLEAR_TICKS then
    st.pref = trunc(3 * st.pref + M.PREF_DIST, 4)
  end
  -- 0x8004A3C8: eye velocity lead (flag bit 0 of 0x800F4350 assumed clear: GUESS)
  if st.pause == 0 then
    wantEye.x = wantEye.x + trunc(3 * V.x, 2)
    wantEye.z = wantEye.z + trunc(3 * V.z, 2)
  end
  wantEye.y = wantEye.y - flySink                                -- helper/flyer: 0x8004A448 (also while paused)

  -- 0x8004A4F4: move the target (first tick: snap)
  if st.first then
    tgt.x = P.x + trunc(F.x, 16); tgt.y = P.y + tH + M.H_BIAS; tgt.z = P.z + trunc(F.z, 16)
  end
  tgt.x = trunc(want.x + 31 * tgt.x, 32)
  tgt.z = trunc(want.z + 31 * tgt.z, 32)
  if air then tgt.y = trunc(want.y + 31 * tgt.y, 32) else tgt.y = trunc(want.y + 15 * tgt.y, 16) end
  -- 0x8004A648: Spike near the top of the screen going up / near the bottom falling: kick the target height
  local vy = V.y or 0
  if sy < (class == M.CLASS_FLY and M.FLY_TOP_Y or 32) and vy < 0 then st.tgtKick = vy - 8 end   -- flyer: 0x30
  if sy >= 209 and vy > 0 then st.tgtKick = math.min(st.tgtKick + trunc(vy, 2), 0x60) end
  tgt.y = tgt.y + st.tgtKick
  st.tgtKick = trunc(st.tgtKick * 7, 8)

  -- 0x8004A714: move the eye (x/z halfway, y 1/32) plus the D-pad height rate and the step kick
  if st.first then
    eye.x, eye.y, eye.z = wantEye.x, wantEye.y, wantEye.z
    st.yaw = mod4096(ratan2(-(tgt.z - eye.z), -(tgt.x - eye.x)))
  else
    eye.x = trunc(wantEye.x + eye.x, 2)
    eye.z = trunc(wantEye.z + eye.z, 2)
    if air then eye.y = trunc(wantEye.y + 63 * eye.y, 64) else eye.y = trunc(wantEye.y + 31 * eye.y, 32) end
    eye.y = eye.y + st.yRate + st.eyeKick
    st.eyeKick = trunc(st.eyeKick * 7, 8)
  end

  -- 0x80048F6C: keep the eye above the ground under it, and at most 1024 above the feet there
  if ground then
    -- the game normalises (feet x - eye x, eye y, feet z - eye z): the raw eye height IS the y component
    local nx, ny, nz = P.x - eye.x, eye.y, P.z - eye.z
    local nl = sqrt(nx * nx + ny * ny + nz * nz)
    local vx, vz = 0, 0
    if nl > 0 then vx, vz = trunc(nx * 4096, nl), trunc(nz * 4096, nl) end
    local h = ground(eye.x + sra(vx, 5), eye.y, eye.z + sra(vz, 5))
    if h and h - M.GROUND_GAP < eye.y and eye.y < h + 0x110 then
      if P.y < h + 0x100 then eye.y = h - M.GROUND_GAP end
      if eye.y < P.y - M.EYE_MAX then eye.y = P.y - M.EYE_MAX end
    end
  end

  -- 0x8004A8A4: the leash: dist = actual horizontal distance; remember this tick
  local dx, dz = tgt.x - eye.x, tgt.z - eye.z
  st.dist = isqrt(dx * dx + dz * dz)
  st.last = {x = P.x, y = P.y, z = P.z}
  st.first = false
  st.yawPrev = st.yaw
  return st
end

-- ------------------------------------------------------------------------------------------------ camera shake
-- 0x80048A00(kind): ignored while a stronger shake runs; x, z = ((v >> 8) & mask) - bias, y = ((v >> 8) & ystep) -
-- ystep / 2 (so +-ystep/2), three LCG steps. sh = st.shake (created on demand), rng = st.rng (vanilla: the shared
-- 0x800AE8F0 seed; here per rig, seeded 0: CHOICE).
local function lcg(st) st.rng = ((st.rng or 0) * 5 + 1) % 65536; return floor(st.rng / 256) end
function M.shake(st, kind)
  local sh = st.shake
  if sh and sh.n > 0 and kind < sh.kind then return st end
  local k = M.SHAKE[kind] or M.SHAKE[0]
  local x = lcg(st) % (k[2] + 1) - k[3]
  local y = (math.floor(lcg(st) / k[4]) % 2) * k[4] - k[5]
  local z = lcg(st) % (k[2] + 1) - k[3]
  st.shake = {n = k[1], kind = kind, x = x, y = y, z = z}
  return st
end

local function half(v) if v < 0 then return -floor(-v / 2) end return floor(v / 2) end
-- 0x80048BBC, once per tick: count - 1, offsets negated, halved below 4 ticks left; returns the eye offset and
-- the target offset (3/2 of it), both PSX, or nil. Added to the final view only (G+0x258 / G+0x260).
function M.shakeTick(st)
  local sh = st.shake
  if not sh or sh.n == 0 then return nil end
  sh.n = sh.n - 1
  sh.x, sh.y, sh.z = -sh.x, -sh.y, -sh.z
  if sh.n < 4 then sh.x, sh.y, sh.z = half(sh.x), half(sh.y), half(sh.z) end
  return {x = sh.x, y = sh.y, z = sh.z}, {x = trunc(3 * sh.x, 2), y = trunc(3 * sh.y, 2), z = trunc(3 * sh.z, 2)}
end

-- ------------------------------------------------------------------------------------------------ L2 look mode
-- Facing angle (4096 units, the direction Spike looks) of a facing vector.
function M.faceAngle(face) return ratan2(face.z, face.x) end

-- sling = the slingback's L2 targeting (EXE +0x46): same view, smaller look-down limit.
function M.lookNew(pos, face, sling)
  local yaw = M.faceAngle(face)
  return {yaw = yaw, ty = M.LOOK.START_TY, pos = {x = pos.x, y = pos.y, z = pos.z}, sling = sling == true,
          off = {x = sra(rcos(yaw) * M.LOOK.AHEAD, 12), z = sra(rsin(yaw) * M.LOOK.AHEAD, 12)}}
end

-- stickx > 0 = right, sticky > 0 = up (vanilla: stick up looks DOWN). Values -1..1 (keys = full tilt), scaled
-- to the pad's -127..127. Spike turns with the view (MEASURED l2c.json; EXE: the stick turns his facing).
-- dyaw / dpitch: the D-pad's part (helper/controls, EXE 0x8004AD60..0x8004AE2C; core/controls.lua lookDpad): added
-- to trunc(stick x / 4) and to the desired target y before the clamp.
function M.lookStep(lk, stickx, sticky, dyaw, dpitch)
  local L = M.LOOK
  local ax = floor(L.STICK_MAX * (stickx or 0) + 0.5)
  local ay = floor(L.STICK_MAX * (sticky or 0) + 0.5)
  lk.yaw = mod4096(lk.yaw - (trunc(ax, L.YAW_DIV) + (dyaw or 0)))
  local want = clamp(lk.ty + L.PITCH_MUL * ay + (dpitch or 0), L.TY_MIN, lk.sling and L.TY_MAX_SLING or L.TY_MAX)
  lk.ty = trunc((L.EASE_Y - 1) * lk.ty + want, L.EASE_Y)
  lk.off = lk.off or {x = sra(rcos(lk.yaw) * L.AHEAD, 12), z = sra(rsin(lk.yaw) * L.AHEAD, 12)}
  lk.off.x = trunc((L.EASE_XZ - 1) * lk.off.x + sra(rcos(lk.yaw) * L.AHEAD, 12), L.EASE_XZ)
  lk.off.z = trunc((L.EASE_XZ - 1) * lk.off.z + sra(rsin(lk.yaw) * L.AHEAD, 12), L.EASE_XZ)
  return lk
end

function M.lookView(lk)
  local e = {x = lk.pos.x, y = lk.pos.y - (lk.crouch and M.LOOK.EYE_UP_CROUCH or M.LOOK.EYE_UP), z = lk.pos.z}
  local ox = lk.off and lk.off.x or sra(rcos(lk.yaw) * M.LOOK.AHEAD, 12)
  local oz = lk.off and lk.off.z or sra(rsin(lk.yaw) * M.LOOK.AHEAD, 12)
  return e, {x = e.x + ox, y = e.y + lk.ty, z = e.z + oz}
end

-- Facing vector (4096 = unit) for a look yaw, for Spike turning with the view.
function M.lookFace(lk) return {x = rcos(lk.yaw), z = rsin(lk.yaw)} end

-- ------------------------------------------------------------------------------------------------ rig blend
-- EXE 0x80047FF0: on a rig switch the final eye/target start at the old ones and move to the new rig's over ~15
-- ticks (b: 96, 72, 54, 40, 30, 22, 16, 12, 9, 6, 4, 3, 2, 1, 0).
function M.blendNew(eye, tgt)
  return {b = M.BLEND_START, eye = {x = eye.x, y = eye.y, z = eye.z}, tgt = {x = tgt.x, y = tgt.y, z = tgt.z}}
end

function M.blendStep(bl) if bl.b > 0 then bl.b = trunc(bl.b * 3, 4) end return bl end

local function mix(old, new, b)
  return {x = trunc(old.x * b + new.x * (128 - b), 128), y = trunc(old.y * b + new.y * (128 - b), 128),
          z = trunc(old.z * b + new.z * (128 - b), 128)}
end

function M.blendApply(bl, eye, tgt)
  if not bl or bl.b <= 0 then return eye, tgt end
  return mix(bl.eye, eye, bl.b), mix(bl.tgt, tgt, bl.b)
end

-- ------------------------------------------------------------------------------------------------ GMod frame
-- PSX (x right, y down, z forward) <-> GMod (x, y, z up); a proper rotation (no mirror), 1 GMod unit = 4 PSX units
-- (exporter scale). PSX angle a (atan2(z, x)) = GMod yaw a * 360 / 4096.
M.SCALE = 4
function M.toPsx(x, y, z)
  return {x = floor(x * 4 + 0.5), y = floor(-z * 4 + 0.5), z = floor(y * 4 + 0.5)}
end
function M.toGmod(p) return p.x / 4, p.z / 4, -p.y / 4 end
function M.yawToDeg(a) return a * 360 / 4096 end
function M.degToYaw(d) return floor(d * 4096 / 360 + 0.5) % 4096 end

-- Field of view: vanilla H = 328 on a 384x240 frame with the 0.742 lens squash -> vertical 2*atan(120 / (328 *
-- 0.742)) = 52.5 deg (MEASURED). Source's fov is the horizontal fov of a 4:3 frame, so the GMod fov with the same
-- vertical view is 2*atan(tan(52.5/2) * 4/3) = 66.6 deg (user decision: match the vertical view).
M.VFOV = 2 * math.deg(atan2(M.PROJ_OFY, M.PROJ_H * M.LENS_Y))
M.FOV = 2 * math.deg(math.atan(math.tan(math.rad(M.VFOV / 2)) * 4 / 3))

return M
