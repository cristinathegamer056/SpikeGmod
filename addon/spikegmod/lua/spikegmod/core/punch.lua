-- Ape Escape's Magic Punch (gadget index 5), pure Lua (no GMod API). docs/punch.md has the study.
-- Source: static disassembly of the RAM captures (build/archive/controlsstudy-scratch/all.asm, SCUS-94423): the punch's
-- per-tick fn 0x8007A514 and draw fn 0x8007CAE0, its state block 0x800F5120 (shared by all gadgets), the punch set
-- e8_6 (disc entry 8: ranges +0x2E1DC, rows +0x2E1F4, events +0x2E230, GAME DATA), the conds / actions its rows use;
-- checked against two research-copy traces (build/archive/gadgetsstudy-scratch/film_5_flick_up.json, g5_flick_up.json:
-- the 'g' field = 0x800F5120, MEASURED 2026-12-09).
-- Glue: spikegmod/input_sv.lua (server tick, hit tests, NW vars), core/movement.lua (punch_crouch state, the hold
-- family's idle row), core/anim_state.lua (hold_* sequences), weapons/spike_punch.lua (glove + spring draw).
--
-- Units: PSX world units, 1 tick = 1/30 s, angles 4096 = 360 deg (here: degrees, GMod yaw). GMod = PSX x 0.25.
-- Tags: EXE / GAME DATA / MEASURED / GUESS / CHOICE.
local M = {}

local floor = math.floor

-- ------------------------------------------------------------------ the punch set e8_6 (GAME DATA)
-- Anim frames are the set's absolute key frames (Spike +0x5C; MEASURED: g5_flick_up.json shows anim 130 at frame 46).
M.SEQ = {[128] = "punch", [129] = "punch_crouch", [130] = "punch_recover"}   -- builder/apeexport.py NAMES
M.FIRST = {[128] = 0, [129] = 19, [130] = 46}       -- GAME DATA ranges +0x2E1DC: 0-18, 19-45, 46-74
M.LAST = {[128] = 18, [129] = 45, [130] = 74}
M.TURN = 30            -- range flags turn type 6 (0x80061A7C): toward the right stick world vector at 0x155/tick
M.SNAP_M = 65          -- EXE action 15 (0x80066198): right m >= 65 -> facing = the right stick's world direction
-- Rows (entry 8 +0x2E1F4; "cond 10" = a flick this tick (scratch 0x1F800062 & 8), "43" = any push (& 0xC), "-8" =
-- right stick not idle, "8" = idle, "30" = anim ended; action 15 on every row into 128 / 129):
--   1:10 -> 128, 1:43 -> 130, 4 / 7 / 11 / 12 / 13:10 -> 128, 17 / 20:10 -> 129, 54:-8 -> 128,
--   128:30 -> 130, 129:30 -> 17, 130:8 -> 1, 130:30 -> 130.
-- Main anims as movement core states (core/movement.lua; the hold family 1 / 4 / 7 / 11-13 / 20 is the main state
-- drawn with the hold_* sequences while the punch is held, core/anim_state.lua):
M.FROM_FLICK = {idle = 128, jog = 128, run = 128, jump_start = 128, jump = 128, fall = 128, crawl = 129}
M.FROM_PUSH = {idle = 130}            -- row 1:43 (a slow push from the hold idle)
M.FROM_HELD = {djump = 128}           -- row 54:-8 (double jump falling, right stick out)

-- ------------------------------------------------------------------ the extension (state block 0x800F5120)
-- +4 target, +6 e (each tick e = (e + target) / 2, EXE 0x8007A84C..), +8 state (0 idle, 1 punching: bodies, 2
-- contact), +0xC/+0xE/+0x10 the glove's world position (draw with a2 = 1), +0x14 / +0x18 the bodies of the last tick.
M.REST = 0x400          -- EXE 0x8007A580 / 0x8007A6E0: target at rest and after contact
M.M_PUNCH = 0x79        -- EXE 0x8007A624 / 0x8007A8B4: right m >= 121 (sltiu 0x79) to punch
M.OUT_SHIFT = 5         -- EXE 0x8007A63C: 128 frame 0: target = m << 5 (m 125 -> 4000, MEASURED 4000)
M.PUNCH_END = 13        -- EXE 0x8007A600: 128 frame 13 with state 1: state 0, target = (m << 3) + 0x400, and while
                        --   the right stick is not idle frame - 1 (one tick more) (EXE 0x8007A670)
M.HOLD_SHIFT = 3        -- EXE 0x8007A660 / 0x8007A690: (m << 3) + 0x400 (128 after frame 13, and all of 130)
M.CROUCH_OUT = 0x1000   -- EXE 0x8007A6BC: 129 frame 19 (its first): state 1, target 0x1000
M.CROUCH_BACK = 14      -- EXE 0x8007A6B0: 129 frames 19 + 14 = 33 and later: state 0, target 0x400
M.AIM_DOT = 0xE10       -- EXE 0x8007A8C8: 130 makes bodies too when m >= 121 and the right stick . facing (pad
                        --   +0x1AC) < 0xE10. GUESS: +0x1AC = cos(stick - facing) x 4096 (stick > 28.5 deg off)
-- Bodies (EXE 0x8007A8D4..0x8007AA00, 0x80072220 alloc, 0x80071E44 register): one tick each, lists 0xD (glove) and
-- 0xC (half way between Spike's feet and the glove, x / z; glove height); +0x20 radius 0x96, +0x24 attack 0x836,
-- +0x26 code 0x202. Kinds 12 / 13 use the club's tester (0x80078088): a monkey sees attack & 0xF0 = 0x30 = the long
-- stun (HP -500, EXE 0x800420C4), like the explosive pellet.
M.BODY_R = 0x96
M.BODY_ATTACK = 0x836
M.BODY_CODE = 0x202
M.CROUCH_BODY_UP = 64   -- EXE 0x8007A92C: in 129 the bodies are 64 higher (y - 0x40) than the glove
-- Contact (EXE 0x8007A6F8..0x8007A73C): the glove body of the last tick got +0x2C >> 28 = 0xA (touched a world hit
-- object, 0x80078C9C) -> PlaySe(0x1C) (2-D), SetRumble(1, 200, 4), target 0x400, state 2. The second check
-- (0x8007A748) reads the +0x14 just cleared (vanilla bug): only the glove body counts.
M.HIT_SOUND = "punch_hit"     -- id 28 (builder/soundexport.py)
M.RUMBLE = {motor = 1, value = 200, ticks = 4}   -- EXE 0x8007A720 / 0x8007A724
-- State 2 (EXE 0x8007A56C..0x8007A5AC): target 0x400; right stick idle (+0x17A = 0) -> state 0; in anim 130 ->
-- SetAnim(1) (the hold idle). No frame rules while in state 2.

-- ------------------------------------------------------------------ the draw (EXE 0x8007CAE0)
-- base = Spike's bone 0 world matrix (spike_b00); crouch posture (+0x70 & 0xF0 = 0x80, anim 129): base x [I | (0, 32,
-- -48)] (32 down, 48 forward). M = base x [I | (0, -16, -64)] (16 up, 64 forward). Spring item 5 drawn with M x
-- diag(min(4096 / e, 1), -, e / 4096) (length 512 e / 4096); glove item 10 at M x (0, 0, -430 e / 4096), scale
-- g = clamp(3 e, 4096, 8192) / 4096. Bone 0 of the e8_6 / hold frames has no rotation (GAME DATA, set e8_6 poses).
M.T_UP, M.T_FWD = 16, 64        -- EXE 0x8007CB1C / 0x8007CB24
M.TIP = 430                     -- EXE 0x8007CBD0
M.SPRING_LEN = 512              -- GAME DATA item 5: z 0..-512
M.CROUCH_DOWN, M.CROUCH_FWD = 32, 48   -- EXE 0x8007CB54..: crouch posture base offset
M.GLOVE_UP = 115                -- MEASURED (g5_*.json at rest: glove 113-117 PSX above the feet = bone 0 + 16;
                                --   GAME DATA bone 0 height 90-101 in 128 / 130)
M.CROUCH_BONE0 = 26             -- GAME DATA: bone 0 height in 129
-- Hidden (0x8007CD0C(0); table 0x800A5EF8 for anims 14..65): 14 / 15 (ledge), 49-51 (crawl hide), 56-65 (water).
-- Movement core names (GUESS: 56-65 = the swim states):
M.HIDE = {hide_start = true, hide = true, hide_end = true, swim_idle = true, swim = true, swim_hurt = true}

-- Glove offset from Spike's feet (forward, up), PSX, for extension e and the anim (129 = crouch).
function M.gloveOffset(e, crouch)
  local f = M.T_FWD + M.TIP * e / 4096
  if crouch then return f + M.CROUCH_FWD, M.CROUCH_BONE0 - M.CROUCH_DOWN + M.T_UP end
  return f, M.GLOVE_UP
end

function M.gloveScale(e)
  return math.max(4096, math.min(8192, 3 * e)) / 4096
end

-- Spring scale along its length (e / 4096) and across it (min(4096 / e, 1): thinner as it stretches).
function M.springScale(e)
  return e / 4096, math.min(4096 / math.max(e, 1), 1)
end

-- The draw in the bone 0 model frame (GMod units; builder/apeexport.py C: PSX (x, y, z) -> (x, z, -y) x 0.25), for
-- extension e (0 = rest) and the crouch posture. Returns {spring = {x, y, z}, glove = {x, y, z}, springScale =
-- {x, y, z} (per model axis), gloveScale}. Used by weapons/spike_punch.lua and the shadow copies (shadow_proxy.lua).
function M.drawLocal(e, crouch)
  if not e or e <= 0 then e = M.REST end
  local by, bz = -M.T_UP, -M.T_FWD
  if crouch then by, bz = by + M.CROUCH_DOWN, bz - M.CROUCH_FWD end
  local function psx(x, y, z) return {x * 0.25, z * 0.25, -y * 0.25} end
  local along, across = M.springScale(e)
  return {spring = psx(0, by, bz), glove = psx(0, by, bz - M.TIP * e / 4096), springScale = {across, along, 1},
          gloveScale = M.gloveScale(e)}
end

-- ------------------------------------------------------------------ machine
local function norm(a) a = a % 360 if a >= 180 then a = a - 360 end return a end
M.norm = norm
local function turnToward(from, to, step)
  local d = norm(to - from)
  if math.abs(d) <= step then return norm(to) end
  return norm(from + (d > 0 and step or -step))
end

function M.new(facing)
  return {anim = nil, frame = 0, e = M.REST, target = M.REST, st = 0, facing = norm(facing or 0), serial = 0,
          punchId = 0, seq = "", phase = "idle", lock = false}
end

local function setAnim(p, a)
  p.anim = a
  p.frame = a and M.FIRST[a] or 0
  p.serial = (p.serial + 1) % 65536
  if a == 128 or a == 129 then p.punchId = p.punchId + 1 end
end

-- One 30 Hz tick. i = {flick (a flick push this tick), push (any push this tick), held (right stick not idle,
-- +0x17A ~= 0), m (right m 0..127), look (world yaw of the right stick, degrees), from (movement core state when no
-- punch anim runs), allowed (alive, punch held)}.
-- Returns {bodies = {{fwd, up, mid = bool}...} (PSX, from Spike's feet along his facing), ended = core state to go
-- to when the punch anim ended ("crawl" / "idle") or nil}.
function M.step(p, i)
  local out = {bodies = {}}
  if not i.allowed then
    if p.anim then setAnim(p, nil) end
    p.st, p.target = 0, M.REST
  end
  -- rows (one per tick; first match wins)
  local a = p.anim
  if a == nil and i.allowed then
    local to
    if i.flick then to = M.FROM_FLICK[i.from or ""] end
    if not to and i.push then to = M.FROM_PUSH[i.from or ""] end
    if not to and i.held then to = M.FROM_HELD[i.from or ""] end
    if to then
      setAnim(p, to)
      if to ~= 130 and (i.m or 0) >= M.SNAP_M and i.look then p.facing = norm(i.look) end   -- action 15
    end
  elseif a == 128 and p.frame > M.LAST[128] then setAnim(p, 130)
  elseif a == 129 and p.frame > M.LAST[129] then setAnim(p, nil); out.ended = "crawl"
  elseif a == 130 and not i.held then setAnim(p, nil); out.ended = "idle"
  elseif a == 130 and p.frame > M.LAST[130] then setAnim(p, 130)
  end
  a = p.anim
  -- turn type 6 (all three anims): toward the right stick at 30 deg / tick while it is out
  if a and i.held and (i.m or 0) > 0 and i.look then p.facing = turnToward(p.facing, i.look, M.TURN) end

  -- the gadget tick (EXE 0x8007A514)
  local m = i.m or 0
  if p.st == 2 then
    p.target = M.REST
    if not i.held then p.st = 0 end
    if a == 130 then setAnim(p, nil); out.ended = "idle"; a = nil end
  elseif a == 128 then
    if p.frame == 0 then
      if m >= M.M_PUNCH then p.st, p.target = 1, m * 2 ^ M.OUT_SHIFT else p.st, p.target = 0, M.REST end
    elseif p.frame == M.PUNCH_END and p.st == 1 then
      p.st, p.target = 0, m * 2 ^ M.HOLD_SHIFT + M.REST
      if i.held then p.frame = p.frame - 1 end
    end
  elseif a == 129 then
    local r = p.frame - M.FIRST[129]
    if r == 0 then p.st, p.target = 1, M.CROUCH_OUT
    elseif r >= M.CROUCH_BACK then p.st, p.target = 0, M.REST end
  elseif a == 130 then
    p.st, p.target = 0, m * 2 ^ M.HOLD_SHIFT + M.REST
  else
    p.st, p.target = 0, M.REST
  end
  p.e = floor((p.e + p.target) / 2)

  -- bodies
  local dot = i.look and math.cos(math.rad(i.look - p.facing)) * 4096 or 4096
  if p.st == 1 or (a == 130 and m >= M.M_PUNCH and dot < M.AIM_DOT) then
    local f, up = M.gloveOffset(p.e, a == 129)
    if a == 129 then up = up + M.CROUCH_BODY_UP end
    out.bodies[1] = {fwd = f, up = up, r = M.BODY_R}
    out.bodies[2] = {fwd = f / 2, up = up, r = M.BODY_R, mid = true}
  end

  if a then p.frame = p.frame + 1 end
  p.seq = a and M.SEQ[a] or ""
  p.phase = a and "punch" or "idle"
  p.lock = a ~= nil
  return out
end

-- The glove body of the last tick touched a hit object: state 2, sound, rumble (EXE 0x8007A6F8..).
function M.contact(p)
  p.target, p.st = M.REST, 2
  return {sound = M.HIT_SOUND, rumble = M.RUMBLE}
end

-- A body {x, y, z, r} touches a target {x, y, z (centre), r, halfH} (GMod units). [helper/hitshape] Kinds 12 / 13
-- go through 0x80078088: the vanilla flat test (was a 3-D sphere): horizontal < b.r + t.r, vertical gap from the
-- target's centre < b.r + t.halfH (defaults to t.r).
function M.touches(b, t)
  local h = math.sqrt((b.x - t.x) ^ 2 + (b.y - t.y) ^ 2)
  return h < b.r + t.r and math.abs(b.z - t.z) < b.r + (t.halfH or t.r)
end

-- World position (GMod units) of a body from Spike's feet (px, py, pz) and facing yaw (degrees).
function M.bodyWorld(b, px, py, pz, yaw)
  local c, s = math.cos(math.rad(yaw)), math.sin(math.rad(yaw))
  return {x = px + c * b.fwd * 0.25, y = py + s * b.fwd * 0.25, z = pz + b.up * 0.25, r = b.r * 0.25}
end

return M
