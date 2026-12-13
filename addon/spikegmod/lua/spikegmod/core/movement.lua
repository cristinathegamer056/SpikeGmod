-- Spike's vanilla movement (Ape Escape, SCUS-94423), pure Lua: no GMod globals. Loaded with include() in GMod;
-- spikegmod/movement.lua feeds it from the Move hook. research/NOTES.md "Movement (vanilla)" has the evidence.
--
-- One call of M.tick = one vanilla logic tick (30 Hz). Units are the game's own: PSX world units, velocities in
-- 1/4096 unit per tick (the game's fixed point, Spike object +0x120/+0x124/+0x128), facing = GMod yaw in degrees.
-- GMod = PSX x 0.25, 30 ticks/s, so 1 PSX unit/tick = 7.5 GMod units/s.
--
-- Origin tags: EXE = read from the game's code (address named), GAME DATA = from the disc/RAM tables, MEASURED = seen
-- in the research copy, CHOICE = GMod-side decision (not vanilla), GUESS = not checked.
local M = {}

local floor, sqrt, abs = math.floor, math.sqrt, math.abs
local atan2 = math.atan2 or math.atan

M.TICK = 1 / 30                      -- EXE: logic counter 0x800EC350 +1 per tick, 30 Hz (research/NOTES.md)
M.GMOD_PER_PSX = 0.25                -- exporter scale
M.UPS_PER_PSX_TICK = 7.5             -- 0.25 * 30

-- Tuning block 0x800EC010.. (EXE: set by 0x8005CA84; named in the game's own debug menu table 0x800AFB..).
M.GRAVT = 173                        -- gravity, x128 per tick -> 5.40625 PSX/tick^2
M.JUMP1 = -1650                      -- jump take-off (action 1, 0x80065C20: vy = (GRAVT + JUMP1) << 7)
M.JUMP2 = -670                       -- jump held at the end of jump_start (action 2, 0x80065D1C: vy += JUMP2 << 7)
M.JUMP3 = -1680                      -- double jump (action 0x13, 0x800661D4: vy = JUMP3 << 7)
M.JUMP4 = 1280                       -- ground pound (action 4, 0x80065DEC: vx = vz = 0, vy = JUMP4 << 7 = 40 down)
M.RUNSP = 1010                       -- run / air speed factor (motion types 4 and 7)
M.JUSP1 = 100                        -- horizontal kept at take-off, percent (action 1)
M.JUSP3 = 60                         -- double jump horizontal factor (action 0x13: ... * JUSP3 >> 12)

M.VMAX_XZ = 0x40000                  -- EXE 0x80063320: |+0x120|, |+0x128| clamp (64 PSX/tick)
M.VMAX_Y = 0x80000                   -- EXE 0x80063398: |+0x124| clamp (128 PSX/tick, the falling speed cap)

-- Acceleration limiter 0x8006699C(limit), table 0x800AEF60 (per ground surface; row 0 = normal ground). EXE.
M.ACCEL_FAST = 49152                 -- field +0, used while +0xEE is set: 12 PSX/tick per tick
M.ACCEL_SLOW = 16384                 -- field +4, used while +0xEE is clear: 4 PSX/tick per tick

M.TURN_STEP = 0x155                  -- EXE 0x80066C90(target, facing, step), 4096 = 360 deg: 29.98 deg/tick
M.TURN_STEP_CRAWL = 0x71             -- EXE 0x80061894: turn type 1 (crouch 17, crawl 19, crawl swing 52): 9.93 deg/tick

-- Left stick (gesture engine 0x8001325C, EXE): m = clamp(((x^2 + y^2) >> 7 - 21) * 127 / 106, 0, 127);
-- class 2 = m 1-70, 4 = 71-124, 8 = >= 125 (controls study).
M.DEAD = 21
M.WALK_MAX, M.JOG_MAX = 70, 124
M.RUN_M = 125                        -- cond 0x0F (0x80065284): m >= 125

-- Anim lengths in ticks (range table 0x8012A45C = disc entry 8 +0x2745C: first/last frame; GAME DATA).
M.FRAMES = {walk = 14, jog = 16, run = 10, jump_start = 3, jump = 26, djump_start = 9, djump = 1, djump_land = 13,
            fall = 1, fall_land = 11}

M.CMD_FULL = 10000                   -- GMod cl_forwardspeed/cl_sidespeed default (garrysmod/lua/menu/problems)

local AIR = {jump_start = true, jump = true, djump_start = true, djump = true, fall = true,
             pound_start = true, pound = true, pound_fall = true}
M.AIR = AIR

-- ------------------------------------------------------------------ reactions (helper/react)
-- Spike's contact handler 0x80066FC8 (EXE, disassembly of research/captures/fossil_field_ram1.bin) and the main-set
-- rows / ranges (disc entry 8, RAM 0x8012A6CC / 0x8012A45C; GAME DATA). docs/moves_study.md "Reactions".
--   hurt   = anim 28, hurt_2 = 27: knock code 0x100 (0x800675A4): speed = table 0x800B0264[idx], anim 28 for idx 0/1,
--            27 otherwise; velocity = -dir * speed (dir = Spike -> the hitting body, 4096 = unit), facing = dir.
--            Range: motion 1 (slide), turn 3 (none); row "end -> idle". 17 / 21 frames.
--   knock  = anim 29 -> 30 knock_air (until on the ground) -> 31 knock_land -> 32 knock_lie -> 33 knock_getup -> idle:
--            every other knock code (0x800677D8; monkey hits 0x200 / 0x201 / 0): speed, angle = table 0x800B0250[idx];
--            velocity = -dir * speed * cos, vy = -speed * sin (up), facing = dir. Rows 32 -> 33 and 33 -> idle run
--            action 37 = 0x80066018 (the 15-tick blink). Motions: 29/30 slide, 31 stop (6), 32/33 stop (0).
--   launch = anim 43: knock code 0x400 (0x800676DC): same table, facing = -dir; motion 7 (air control), turn 2;
--            row "on the ground -> idle" with the landing action 12 (0x80066770, hard landing check).
--   trip   = anim 47 (banana peel body 0x600, 0x800672B0): velocity kept; motion 6 (target 0, slow limiter); rows:
--            jump pressed (cond 49) -> jump; stopped (cond 32: |v| <= 4 PSX/tick) -> 48 trip_end (13) -> idle.
--   hard_land = anim 75 (landing action 0x80066770 with the fall counter >= 6): motion 0, 64 frames, end -> idle.
--   swim_hurt = anim 76 (any hit while swimming, class C): velocity -dir * 16, blink 15; motion 12; 14 -> swim (71).
-- Contacts are ignored (0x80067078..0x800670A4) while Spike is in class D (knock 29-33, hard_land 75), in anim 76
-- or 34, or while the blink counter (HUD +0x1E = 0x800F4DCE) is above 0.
M.KNOCK_TABLE = {[0] = {0, 682}, {24, 682}, {40, 682}, {56, 568}, {160, 170}}   -- 0x800B0250: speed, angle (4096)
M.BUMP_TABLE = {[0] = 24, 8, 0, 16, 24, 40}                                     -- 0x800B0264: speed
M.SWIM_KNOCK = 16                    -- EXE 0x800675E8 / 0x800677FC: in water -dir << 4 = 16 PSX/tick
M.BLINK_TICKS = 15                   -- EXE 0x80066018: HUD +0x1E = 15 (Spike hidden on odd values, 0x80063A80)
M.BUMP_REPEAT = 6                    -- EXE 0x80067414: hit while in 27/28 with +0xEF >= 6 -> knock code 0x202
M.TRIP_STOP = 4                      -- EXE cond 32 (0x80065BB0): |+0x30|, |+0x38| <= 4 PSX/tick
M.REACT = {hurt = 17, hurt_2 = 21, knock = 5, knock_air = 0, knock_land = 13, knock_lie = 14, knock_getup = 15,
           launch = 0, trip = 0, trip_end = 13, hard_land = 64}            -- frames (range table, GAME DATA)
-- [helper/stadium-map] Hurting floor (lava, docs/stadium.md "Surfaces"; EXE 0x80062508 rows 1-3): anim 77 (motion 8,
-- stand still; class D) held while +0xF1 = 15 counts down (0x80067034), then vy = 0xFFF80000 >> 12... = -128
-- PSX/tick and anim 43 (launch: air control until the ground). MEASURED (research copy, Stadium lava): 15 ticks of
-- 77 without movement, vy -122.6 a tick later (-128 + gravity), 392 u up, ~47 ticks in the air, one hit per bounce.
-- The glue (spikegmod/levels/hazards.lua) calls M.lavaHit and does Damage(1) + PlaySe 51 itself.
M.LAVA_HOLD = 15
M.LAVA_VY = -128 * 4096
M.REACT.lava = M.LAVA_HOLD
M.FRAMES.swim_hurt = 14
-- Ground pound (helper/react, EXE + GAME DATA; docs/moves_study.md "Ground pound"): rows 8 / 9 / 10 / 54 (also 12 /
-- 13 / 25 / 26, not core states) cond 11 (0x80065214: no left stick and L3 held) -> 21 pound_start (4 f) -> 22
-- pound (5 f; action 4 at its end) -> 23 pound_fall (1-frame loop, motion 7 air control) -> on the ground (cond 19)
-- 69 pound_land (21 f, motion 0) with landing action 12 -> idle. Motion 9 (0x80061FE8) zeroes the whole velocity
-- (+0x120..+0x128) after the gravity, so Spike hangs in the air for 9 ticks. Landing action 12 in anim 69 (0x80066784):
-- dust + camera shake 1 (0x8006BF84) always; with the fall counter >= 6: anim 24 pound_hurt (54 f) instead of 75.
M.FRAMES.pound_start, M.FRAMES.pound, M.FRAMES.pound_land, M.FRAMES.pound_hurt = 4, 5, 21, 54
-- Crouch stand-up (helper/react): rows 17 / 19 / 20 cond 26 (jump pressed) -> 68 (16 f, motion 6) -> idle.
-- Crawl hide (helper/react; poses: lying flat, hands over the head): rows 17 / 19 / 20 cond 4 (right stick idle and
-- R3 held, 0x800650A8) -> 49 hide_start (10 f) -> 50 hide (29-frame loop while R3 held; cond -4 -> 51) -> 51
-- hide_end (10 f) -> 17 crouch. Class 8, motion 0.
M.FRAMES.crouch_up, M.FRAMES.hide_start, M.FRAMES.hide_end = 16, 10, 10
-- vanilla posture class (range flags >> 28; Spike +0x70 & 0xF0 >> 4) per core state, for the camera
M.CLASS = {idle = 1, walk = 2, jog = 2, run = 3, jump_start = 4, jump = 4, djump_start = 4, djump = 4, djump_land = 0,
           fall = 0, fall_land = 0, crawl = 8, swing = 0, swim_idle = 12, swim = 12, swim_hurt = 12, hurt = 0,
           hurt_2 = 0, knock = 13, knock_air = 13, knock_land = 13, knock_lie = 13, knock_getup = 13, launch = 0,
           trip = 10, trip_end = 0, hard_land = 13, pound_start = 11, pound = 11, pound_fall = 11, pound_land = 0,
           pound_hurt = 0, crouch_up = 0, hide_start = 8, hide = 8, hide_end = 8, crawl_swing = 8}
M.CLASS.lava = 13                    -- [helper/stadium-map] anim 77: class D (docs/stadium.md, GAME DATA)
local RISE = {knock = true, knock_air = true, launch = true}   -- may leave the ground (vy < 0 from the knock)
M.RISE = RISE
-- helper/hoop (begin): Super Hoop core states (functions at the end of this file). "hoop" = the hoop set's anims
-- 128-140 (poses / spin, range class 0), "hoop_run" = anim 141 (class 0). A hoop body touching something sets anim 36
-- (fall) with vy -8 (EXE 0x80098AC4..0x80098AE0); fall is an AIR state, so it can rise.
M.CLASS.hoop, M.CLASS.hoop_run = 0, 0
-- helper/hoop (end)
-- [helper/race] the dash zone's run, main anim 6 ("dash", docs/RACE.md "Vanilla", EXE): entered by a dash zone (Stadium
-- Attack's speed gates; Spike Race's rings) through 0x80066EEC(dir, 30) -> Spike update 0x80061078: facing = dir,
-- velocity = dir * 32 PSX/tick at once, SetAnim(6), PlaySe(39). Anim 6 (range table 0x8012A45C): the run frames, turn
-- type 1 (0x71 while the stick is out), motion 15 (0x80062314): target = facing * RUNSP >> 3 (126.25 PSX/tick), its own
-- limiter 0x6000 (6 PSX/tick per tick); the integrator clamp (64 PSX/tick per axis) still applies. Row (6, cond 60, 5):
-- cond 60 counts +0xDE (30) down, at 0 -> run (anim 5). Range class: the run's (GUESS: the same run frames).
M.DASH_TICKS = 30          -- EXE 0x80066EEC(dir, 30): +0xDE = 30
M.DASH_START = 32          -- EXE 0x80061078: previous velocity = dir << 5 (32 PSX/tick)
M.DASH_ACCEL = 0x6000      -- EXE motion 15: limiter 0x6000
M.CLASS.dash = 3
-- helper/flyer (begin): Sky Flyer core states (functions at the end of this file). Range flags of set e8_7 (GAME DATA,
-- entry 8 +0x2F5B8): 128 0x02000002, 129 0x22000302, 130 0x01000402, 131 0x51070003, 132 0x51070501, 133 0x02000003
-- (byte 4 low nibble = turn type, byte 5 = motion type, byte 6 = per-tick action, byte 7 = +0x70 posture: class =
-- high nibble). 131 / 132 = class 5 (the camera's "state 0x50, Sky Flyer only"); they are air states (gravity always).
M.CLASS.fly_spin, M.CLASS.fly_spin_walk, M.CLASS.fly_spin_run = 0, 2, 0
M.CLASS.fly_takeoff, M.CLASS.fly, M.CLASS.fly_land = 5, 5, 0
AIR.fly_takeoff, AIR.fly = true, true
-- helper/flyer (end)
-- helper/punch (begin): Magic Punch (docs/punch.md, core/punch.lua). The punch set's anims are the server machine's
-- (SpikeSwingSeq, as the club): 128 punch and 130 recover run as the core's "swing" state (motion 8 / 0: Spike stays,
-- turn 6 = the machine's facing), 129 crouch punch as "punch_crouch" (range class 8, motion 0, turn 6; row 129:30 ->
-- 17 = back to crawl). inp.hold = the punch is held: the main "hold" family (anims 1 / 4 / 7 / 11-13 / 20, EXE
-- 0x80067A1C) whose idle has no walk row (GAME DATA main rows of anim 1: 24, 50, 13, 14, 26, 30 only: a walk-class
-- stick keeps Spike standing).
M.CLASS.punch_crouch = 8
-- helper/punch (end)

-- ------------------------------------------------------------------ integer helpers (MIPS semantics)
local function sra(x, n) return floor(x / 2 ^ n) end           -- arithmetic shift right
local function trunc(x) if x < 0 then return -floor(-x) end return floor(x) end
local function tdiv(a, b) return trunc(a / b) end               -- MIPS div
M.trunc = trunc

-- ------------------------------------------------------------------ stick
-- Processed magnitude m (0..127) from raw stick x, y (-128..127, centre 0). EXE 0x800136A4..0x80013704.
function M.stickM(x, y)
  local v = sra(x * x + y * y, 7)
  if v < M.DEAD then return 0 end
  local m = floor((v - M.DEAD) * 127 / 106)
  if m > 127 then m = 127 end
  return m
end

function M.stickClass(m)
  if m <= 0 then return 0 elseif m <= M.WALK_MAX then return 2 elseif m <= M.JOG_MAX then return 4 end
  return 8
end

-- Raw stick from a usercmd's forward/side move (analog path: gamepads, the input helper, bots). y = forward (up).
function M.rawFromCmd(forward, side)
  local function r(v)
    local x = v / M.CMD_FULL * 127
    x = x < 0 and -floor(-x + 0.5) or floor(x + 0.5)
    if x > 127 then x = 127 elseif x < -128 then x = -128 end
    return x
  end
  return r(side), r(forward)
end

-- Interface for the input path (helper/input): raw stick x (right +), y (up +), -128..127 -> forward, side values
-- to put in the usercmd (and clear IN_FORWARD/IN_BACK/IN_MOVELEFT/IN_MOVERIGHT so it is read as analog).
function M.cmdFromStick(x, y)
  return y / 127 * M.CMD_FULL, x / 127 * M.CMD_FULL
end

-- The pad path (spikegmod/input.lua CreateMove): raw left stick -> forward, side for the usercmd, or nil when the
-- stick is inside the vanilla dead zone (m 0: leave the usercmd and its movement keys alone).
function M.padCmd(x, y)
  if M.stickM(x, y) <= 0 then return nil end
  return M.cmdFromStick(x, y)
end

-- Smallest raw radius whose m is at least `m` (used to turn a chosen m into a stick for the keyboard modes).
function M.radiusForM(m)
  if m <= 0 then return 0 end
  for r = 1, 181 do
    if M.stickM(r, 0) >= m or (r > 127 and M.stickM(127, r - 127) >= m) then return r end
  end
  return 181
end

-- Keyboard gaits (CHOICE, the user picks; ConVar spike_kb_gait). Keys are a digital stick: full tilt per pressed
-- axis (m 125 straight, 127 diagonal, as a pad's square gate). Modifiers: walk = +walk (Alt), sprint = +speed (Shift).
--   0: keys = run (full stick); hold Walk = walk (m = walkM)
--   1: keys = run (full stick); hold Walk = jog (m = jogM)
--   2: keys = jog (m = jogM); hold Sprint = run; hold Walk = walk (m = walkM)
M.KB_MODES = {[0] = "keys run, Walk key walks", [1] = "keys run, Walk key jogs",
              [2] = "keys jog, Sprint key runs, Walk key walks"}
M.KB_WALK_M, M.KB_JOG_M = 40, 100    -- CHOICE defaults (spike_kb_walk_m / spike_kb_jog_m): 5 and 12 PSX/tick

-- -> m, or nil to keep the full digital stick. full = m of the pressed keys at full tilt.
function M.keyboardM(mode, walk, sprint, walkM, jogM, full)
  walkM, jogM = walkM or M.KB_WALK_M, jogM or M.KB_JOG_M
  mode = floor(tonumber(mode) or 0)
  if mode == 1 then
    if walk then return math.min(jogM, full) end
  elseif mode == 2 then
    if walk then return math.min(walkM, full) end
    if sprint then return nil end
    return math.min(jogM, full)
  else
    if walk then return math.min(walkM, full) end
  end
  return nil
end

-- Stick input for one tick: direction (unit, GMod world x/y), m, class.
-- keys = {fwd = -1/0/1, side = -1/0/1} when movement keys are held (digital), else nil (analog forward/side).
function M.stickInput(forward, side, moveYaw, keys, kb)
  local rx, ry
  if keys then
    rx, ry = keys.side * 127, keys.fwd * 127
  else
    rx, ry = M.rawFromCmd(forward, side)
  end
  local m = M.stickM(rx, ry)
  if keys and m > 0 and kb then
    local km = M.keyboardM(kb.mode, kb.walk, kb.sprint, kb.walkM, kb.jogM, m)
    if km then m = km end
  end
  local dx, dy = 0, 0
  if m > 0 then
    local a = math.rad(moveYaw or 0)
    local fx, fy = math.cos(a), math.sin(a)          -- forward
    local sx, sy = math.sin(a), -math.cos(a)         -- right
    dx, dy = ry * fx + rx * sx, ry * fy + rx * sy
    local l = sqrt(dx * dx + dy * dy)
    if l > 0 then dx, dy = dx / l, dy / l end
  end
  return {dx = dx, dy = dy, m = m, class = M.stickClass(m)}
end

-- ------------------------------------------------------------------ facing
local function yawDiff(a, b) return (a - b + 540) % 360 - 180 end
local function vec4096(yaw)
  local r = math.rad(yaw)
  return trunc(4096 * math.cos(r)), trunc(4096 * math.sin(r))
end
M.vec4096 = vec4096

-- Rotate yaw toward target yaw by at most step (4096 units per turn). EXE 0x80066C90: snaps when within the step.
function M.turn(yaw, targetYaw, step)
  local stepDeg = step * 360 / 4096
  local d = yawDiff(targetYaw, yaw)
  if abs(d) <= stepDeg then return targetYaw % 360 end
  return (yaw + (d > 0 and stepDeg or -stepDeg)) % 360
end

-- ------------------------------------------------------------------ state
function M.new(yaw)
  return {anim = "idle", t = 0, face = yaw or 0, vx = 0, vz = 0, vy = 0, ee = true,
          jumpPending = false, jumpDown = false, djYaw = nil, m = 0, blink = 0, bumps = 0}
end

-- Jump button edge. Vanilla's jump (cond 0x1A) and double jump (cond 0x26) test the pad's PRESSED bits (new press
-- this tick), not the held bits; action 2 reads the held bits. Call with the raw button state on every engine move:
-- a press sets s.jumpPending (consumed by the next M.tick), holding does not press again.
-- tb_run7: the GMod hook used mv:KeyPressed(IN_JUMP), but it strips IN_JUMP from the move buttons (so the engine
-- does not jump too), and the engine saves those stripped buttons as the next command's "old" buttons: KeyPressed
-- was true on EVERY command while the button was held, so a held jump double-jumped as soon as |vy| < 38 (rise 533
-- PSX = 133 u instead of 382 = 95.5 u; live 135.8). The edge is kept here, in the core's own state.
function M.jumpButton(s, down)
  down = down and true or false
  if down and not s.jumpDown then s.jumpPending = true end
  s.jumpDown = down
end

local function enter(s, anim)
  s.anim = anim; s.t = 0
  if anim ~= "djump_start" and anim ~= "djump" then s.djYaw = nil end
end

-- Acceleration limiter 0x8006699C: move prev (vx, vz) toward the target by at most `limit` (1/4096 units).
-- Returns new vx, vz and whether it clamped.
function M.limit(px, pz, tx, tz, limit)
  local dx, dz = tdiv(tx - px, 64), tdiv(tz - pz, 64)
  local L = floor(sqrt(dx * dx + dz * dz))
  if limit < L * 64 then
    return px + tdiv(dx * limit, L), pz + tdiv(dz * limit, L), true
  end
  return tx, tz, false
end

-- Motion targets by motion type (switch 0x80061C14, table 0x800A5AC8), 1/4096 units per tick.
local function targetRun(fx, fz, m)       -- type 4 (run): ((face * m) >> 7) * RUNSP >> 5
  return sra(sra(fx * m, 7) * M.RUNSP, 5), sra(sra(fz * m, 7) * M.RUNSP, 5)
end
local function targetWalk(fx, fz, m)      -- type 3 (walk, jog): face * m / 8 (rounded toward 0)
  return tdiv(fx * m, 8), tdiv(fz * m, 8)
end
local function targetCrawl(fx, fz, m)     -- type 2 (crawl): (face / 2 * m) >> 2
  return sra(tdiv(fx, 2) * m, 2), sra(tdiv(fz, 2) * m, 2)
end
M.targetRun, M.targetWalk, M.targetCrawl = targetRun, targetWalk, targetCrawl

-- One vanilla tick. inp = {stick = M.stickInput(...), jumpHeld, grounded (engine), swing (bool), aimYaw,
-- swingFacing, crouch (bool)}. swingFacing = the swing machine's facing (core/swing.lua via input_sv.lua, which
-- already turns 30 deg/tick toward the push/stick and spins): when given, Spike's facing IS that yaw during the swing
-- (one facing for body, camera and hit tests). Without it (old attack-button swing) he turns toward aimYaw at 0x155. s.jumpPending must be set by the caller when the jump button went down since the last tick.
function M.tick(s, inp)
  local st = inp.stick or {dx = 0, dy = 0, m = 0, class = 0}
  local m, class = st.m, st.class
  s.m = m
  local grounded = inp.grounded and true or false
  local pressed = s.jumpPending
  s.jumpPending = false

  -- blink counter HUD +0x1E: -1 per tick (EXE 0x80063580; GUESS: before this tick's transitions)
  if (s.blink or 0) > 0 then s.blink = s.blink - 1 end

  -- gravity (0x8006163C): every tick; ground contact zeroes it (GMod: the engine's ground state). A knock that
  -- throws Spike up (vy < 0) is not caught by the ground on its first ticks (the engine has not moved him yet).
  if grounded and not AIR[s.anim] and not (RISE[s.anim] and s.vy < 0) then
    s.vy = 0
  else
    s.vy = s.vy + M.GRAVT * 128
  end

  local oldFx, oldFz = vec4096(s.face)
  local lwx, lwz = trunc(4096 * st.dx), trunc(4096 * st.dy)
  local dotOld = lwx * oldFx + lwz * oldFz                -- pad +0x1B0: stick . facing before this tick's turn
  local vyInt = trunc(s.vy / 4096)
  local ended = function(n) return s.t >= n end

  -- gadget swing (club/net sets: motion 6/8 = stop, +0xEE cleared; turn types 6/7 = toward the swing at 0x155)
  if inp.swing and not M.REACT[s.anim] and not M.MV2[s.anim] then   -- a reaction holds the controls (no rows);
    -- helper/moves2: push / wall stop / ledge / bar anims have no gadget-set rows either
    -- crawl swing (main anim 52, class 8, motion 0; helper/react): the swing machine names it (inp.swingSeq)
    local want = inp.swingSeq == "crawl_swing" and "crawl_swing" or "swing"
    if inp.swingSeq == "punch_crouch" then want = "punch_crouch" end   -- helper/punch: anim 129
    if s.anim ~= want then enter(s, want) end
  elseif s.anim == "punch_crouch" then
    enter(s, "crawl")                                              -- helper/punch: row 129:30 -> 17
  elseif s.anim == "swing" then
    enter(s, grounded and "idle" or "jump")
  elseif s.anim == "crawl_swing" then
    enter(s, "crawl")                                              -- row 52 -> 19
  end

  -- transitions: the main set's rows (disc entry 8 +0x276CC), first match wins, then the row's action
  local a = s.anim
  local landed = grounded and s.vy >= 0
  local falling = not grounded and vyInt >= 17                  -- cond 0x18 (0x80065474): > 64 below, vy >= 17
  if a == "swing" or a == "crawl_swing" or a == "punch_crouch" then
    -- no main-set rows while a gadget anim plays
  elseif M.REACT[a] then
    M.reactRows(s, a, landed, pressed)
  elseif a == "dash" then                                        -- [helper/race] row (6, cond 60, 5)
    -- cond 60 counts +0xDE (30) down and fires at 0: on the 30th tick in anim 6 (GUESS: decrement before the test)
    if ended(M.DASH_TICKS - 1) then enter(s, "run") end
  elseif a == "hoop" or a == "hoop_run" then
    M.hoopRows(s, a, inp, class, pressed, falling)               -- helper/hoop: the hoop set's rows
  elseif M.FLY[a] then
    M.flyerRows(s, a, inp, class, m, landed)                     -- helper/flyer: the flyer set's rows
  elseif M.MV2[a] then
    M.moves2Rows(s, a, inp, st, pressed)                         -- helper/moves2: rows 38-42, 66 / 67, 14 / 15
  elseif M.pushFrom(s, a, inp, falling) then
    -- helper/moves2: jog / run cond 21 (wall ahead within 30 deg) -> 38 push_start, action 10
  elseif a == "crawl" and grounded and pressed then
    -- rows 17 / 19 / 20, cond 26 (jump pressed) -> 68 (16 frames, stand up, motion 6; no jump action) -> idle
    enter(s, "crouch_up")
  elseif a == "crawl" and grounded and inp.r3 and not inp.swing then
    enter(s, "hide_start")                                      -- rows 17 / 19 / 20 cond 4 (R3 held, right stick idle)
  elseif a == "crouch_up" then
    if ended(M.FRAMES.crouch_up) then enter(s, "idle") end      -- row 68 -> 0
  elseif a == "hide_start" then
    if ended(M.FRAMES.hide_start) then enter(s, "hide") end     -- row 49 -> 50
  elseif a == "hide" then
    if not inp.r3 then enter(s, "hide_end") end                 -- row 50 cond -4 -> 51
  elseif a == "hide_end" then
    if ended(M.FRAMES.hide_end) then enter(s, "crawl") end      -- row 51 -> 17
  elseif a == "crawl" and grounded and (inp.crouch or class ~= 0) then
    -- rows 17:-12 -> 19 (stick out: crawl), 19:12 -> 17 (stick centred: crouch), 17:-11 -> 18 (L3 let go with the
    -- stick centred: stand up). While the stick is out L3 does not have to be held (helper/controls, EXE rows).
  elseif a == "crawl" then
    enter(s, "idle")
  elseif inp.crouch and grounded and class == 0 and (a == "idle" or a == "walk") then
    -- CHOICE: GMod crouch (IN_DUCK) = vanilla L3. Rows 0:11 -> 16 (no left stick and L3 held), 2:50 -> 16 (walk, stick
    -- centred, L3 pressed): never with the stick out (jog / run first drop to idle, rows 3:12 / 5:12).
    enter(s, "crawl")
  elseif a == "idle" then
    if falling then enter(s, "fall")
    elseif class == 2 and inp.hold then                         -- helper/punch: hold idle 1 has no walk row
    elseif class == 2 then enter(s, "walk")                     -- cond 0x37 (class & 2)
    elseif class == 4 then enter(s, "jog")                      -- cond 0x0D
    elseif class == 8 then enter(s, "run")                      -- cond 0x0E
    elseif pressed then enter(s, "jump_start"); M.actionJump(s) end
  elseif a == "walk" then
    if class == 0 then enter(s, "idle")
    elseif class == 4 then enter(s, "jog")
    elseif class == 8 then enter(s, "run")
    elseif falling then enter(s, "fall")
    elseif pressed then enter(s, "jump_start"); M.actionJump(s) end
  elseif a == "jog" then
    if falling then enter(s, "fall")
    elseif pressed then enter(s, "jump_start"); M.actionJump(s)
    elseif class == 0 then enter(s, "idle")
    elseif m >= M.RUN_M then enter(s, "run") end
  elseif a == "run" then
    if pressed then enter(s, "jump_start"); M.actionJump(s)
    elseif class == 0 then enter(s, "idle")
    elseif m >= 1 and m <= 123 then enter(s, "jog")             -- cond 0x11 (0x800652B4)
    elseif falling then enter(s, "fall") end
  elseif inp.l3 and class == 0 and (a == "jump_start" or a == "jump" or a == "djump") and not (a ~= "jump_start" and landed) then
    enter(s, "pound_start")                                     -- cond 11 (rows 8 first; 9 / 10 / 54 after landing)
  elseif a == "pound_start" then
    if ended(M.FRAMES.pound_start) then enter(s, "pound") end   -- row 21 -> 22
  elseif a == "pound" then
    if ended(M.FRAMES.pound) then enter(s, "pound_fall"); M.actionPound(s) end   -- row 22 -> 23, action 4
  elseif a == "pound_fall" then
    if landed then                                              -- row 23 cond 19 -> 69, action 12
      enter(s, "pound_land")
      if (s.fallCap or 0) >= M.HARD_LAND_TICKS then enter(s, "pound_hurt") end
    end
  elseif a == "pound_land" or a == "pound_hurt" then
    if ended(M.FRAMES[a]) then enter(s, "idle") end             -- rows 69 / 24 -> 0
  elseif a == "jump_start" then
    if ended(M.FRAMES.jump_start) then
      enter(s, "jump")
      if inp.jumpHeld then s.vy = s.vy + M.JUMP2 * 128 end     -- action 2: held -> higher jump
    end
  elseif a == "jump" then
    if landed then enter(s, "idle"); M.landAction(s)              -- row 9/10 -> 0, action 12
    elseif pressed and abs(vyInt) < 38 then                     -- cond 0x26 (0x800656DC): near the top only
      enter(s, "djump_start"); M.actionDoubleJump(s, st)
    end
  elseif a == "djump_start" then
    if ended(M.FRAMES.djump_start) then enter(s, "djump") end
  elseif a == "djump" then
    if landed then enter(s, "djump_land"); M.landAction(s) end      -- row 54 -> 55, action 12
  elseif a == "djump_land" then
    if m >= M.RUN_M then enter(s, "run")
    elseif ended(M.FRAMES.djump_land) then enter(s, "idle") end
  elseif a == "fall" then
    if landed then enter(s, "fall_land"); M.landAction(s) end       -- row 36 -> 37, action 12
  elseif a == "fall_land" then
    if m >= 1 and m <= 123 then enter(s, "jog")
    elseif m >= M.RUN_M then enter(s, "run")
    elseif ended(M.FRAMES.fall_land) then enter(s, "idle") end
  end
  local pre = a
  a = M.hoopEnter(s, s.anim, inp, pre)                           -- helper/hoop: gadget rows after the main rows
  a = M.flyerEnter(s, a, inp, pre)                               -- helper/flyer: the flyer set's rows from main anims
  if inp.fly and (a == "fly_takeoff" or a == "fly") then M.flyerAction7(s, inp.fly) end   -- range byte 6 = 7

  -- turning (turn type = low nibble of the range flags; switch 0x800617A8)
  local stickYaw = math.deg(atan2(st.dy, st.dx))
  if a == "walk" or a == "jog" or a == "run" then
    if class ~= 0 then s.face = M.turn(s.face, stickYaw, M.TURN_STEP) end
  elseif a == "crawl" or a == "crawl_swing" then
    -- turn type 1 (case 0x80061854 of the switch, table 0x800A5A98): with the left stick (+0x5C) Turn(stick world
    -- vector, facing, 0x71). Range flags low nibble = 1 for anims 17, 19 and 52 (crawl swing; table 0x8012A45C,
    -- fossil_field_ram1.bin: 0x86000031 / 0x85000231 / 0x84000031). Motion 0 still keeps Spike in place.
    if class ~= 0 then s.face = M.turn(s.face, stickYaw, M.TURN_STEP_CRAWL) end
  elseif a == "djump_start" or a == "djump" then
    if s.djYaw then s.face = M.turn(s.face, s.djYaw, M.TURN_STEP) end
  elseif a == "launch" or a == "hoop" then                       -- anim 43 / hoop 128-140: turn type 2
    if class ~= 0 then s.face = M.turn(s.face, stickYaw, M.TURN_STEP) end
  elseif a == "dash" then                                        -- [helper/race] anim 6: turn type 1 (0x71)
    if class ~= 0 then s.face = M.turn(s.face, stickYaw, M.TURN_STEP_CRAWL) end
  elseif a == "hoop_run" then                                    -- helper/hoop: anim 141 turn type 1 (0x71)
    if class ~= 0 then s.face = M.turn(s.face, stickYaw, M.TURN_STEP_CRAWL) end
  elseif a == "fly_spin" or a == "fly_spin_walk" or a == "fly_spin_run" then   -- helper/flyer: 128-130 turn type 2
    if class ~= 0 then s.face = M.turn(s.face, stickYaw, M.TURN_STEP) end
  elseif a == "fly" then                                          -- helper/flyer: 132 turn type 1 (0x71)
    if class ~= 0 then s.face = M.turn(s.face, stickYaw, M.TURN_STEP_CRAWL) end
  elseif M.PUSH[a] and s.pushYaw then                            -- helper/moves2: turn type 10 (facing = the wall's -normal)
    s.face = s.pushYaw
  elseif (a == "swing" or a == "punch_crouch") and inp.swingFacing then   -- helper/punch: 129 turn 6 = the machine's
    s.face = inp.swingFacing % 360
  elseif a == "swing" and inp.aimYaw then
    s.face = M.turn(s.face, inp.aimYaw, M.TURN_STEP)
  end

  -- motion target
  local fx, fz = vec4096(s.face)
  local tx, tz = 0, 0
  if a == "walk" or a == "jog" then
    if class ~= 0 and dotOld > 0 then tx, tz = targetWalk(fx, fz, m) end   -- else: turn on the spot
  elseif a == "run" then
    tx, tz = targetRun(fx, fz, m)
  elseif (AIR[a] and a ~= "fall" and not M.FLY[a]) or a == "launch" then   -- type 7: stick direction, not facing
    tx, tz = sra(sra(lwx * m, 7) * M.RUNSP, 5), sra(sra(lwz * m, 7) * M.RUNSP, 5)
  elseif a == "fall" or a == "hurt" or a == "hurt_2" or a == "knock" or a == "knock_air" then
    tx, tz = tdiv(s.vx * 4000, 4096), tdiv(s.vz * 4000, 4096)     -- type 1 (0x80061C54): slide, x 4000/4096 per tick
    s.ee = false
  elseif a == "knock_land" or a == "trip" or a == "crouch_up" then   -- type 6 (0x80061EFC): 0, +0xEE cleared
    s.ee = false
  elseif a == "crawl" then
    if class ~= 0 then tx, tz = targetCrawl(fx, fz, m) end
  elseif a == "swing" then
    s.ee = false
  elseif a == "dash" then                                         -- [helper/race] motion 15
    tx, tz = sra(fx * M.RUNSP, 3), sra(fz * M.RUNSP, 3)
  elseif a == "hoop_run" then                                     -- helper/hoop: motion 16
    tx, tz = M.hoopRunTarget(s, fx, fz, inp)
  elseif a == "fly_spin_walk" then                                -- helper/flyer: 129 motion 3 (walk / jog)
    if class ~= 0 and dotOld > 0 then tx, tz = targetWalk(fx, fz, m) end
  elseif a == "fly_spin_run" then                                 -- helper/flyer: 130 motion 4 (run)
    tx, tz = targetRun(fx, fz, m)
  elseif a == "fly" then                                          -- helper/flyer: 132 motion 5
    tx, tz = M.flyTarget(lwx, lwz, m)
  end

  if M.MV2[a] then                                                -- helper/moves2: motions 3 / 11 / 6 / 1 / 0
    local x, z = M.moves2Target(s, a, st, dotOld)
    if x then tx, tz = x, z end
  end
  tx, tz = M.slopeStep(s, inp, tx, tz, grounded and s.vy >= 0)    -- helper/moves2: slope scale / push, wall bump

  if a == "lava" then s.vx, s.vz = 0, 0; tx, tz = 0, 0 end       -- [helper/stadium-map] motion 8: stand still
  if a == "pound_start" or a == "pound" then                      -- motion 9: whole velocity 0, no limiter
    s.vx, s.vy, s.vz = 0, 0, 0
    tx, tz = 0, 0
  end

  -- acceleration limiter (0x80062838 / 0x80062900): +0xEE set -> 12/tick, a clamp clears it; clear -> 4/tick, a
  -- tick that reaches the target sets it again. helper/moves2: with +0xEE clear, M.slopeStep already limited the target
  -- by 4/tick (EXE 0x80062734), so this pass reaches it and sets +0xEE: from rest 12, 16, 28, 30 (was 12, 16, 20 ...).
  local clamped
  if a == "dash" then                                             -- [helper/race] motion 15's own limiter
    s.vx, s.vz = M.limit(s.vx, s.vz, tx, tz, M.DASH_ACCEL)
  elseif s.ee then
    s.vx, s.vz, clamped = M.limit(s.vx, s.vz, tx, tz, M.ACCEL_FAST)
    if clamped then s.ee = false end
  else
    s.vx, s.vz, clamped = M.limit(s.vx, s.vz, tx, tz, M.ACCEL_SLOW)
    if not clamped then s.ee = true end
  end

  -- integrator clamps (0x80063320..0x800633CC)
  local function cl(v, lim) if v > lim then return lim elseif v < -lim then return -lim end return v end
  s.vx, s.vz, s.vy = cl(s.vx, M.VMAX_XZ), cl(s.vz, M.VMAX_XZ), cl(s.vy, M.VMAX_Y)
  -- fall counter Spike +0xFC (EXE 0x800633D0..0x800633F4, right after the vy clamp): +1 on every tick that ends
  -- with vy exactly at the falling cap 0x80000, any other tick resets it to 0
  if s.vy == M.VMAX_Y then s.fallCap = math.min((s.fallCap or 0) + 1, 255) else s.fallCap = 0 end
  if a == "fly_spin_walk" then s.t = s.t + m * 32 - 1 end         -- helper/flyer: 129 counts frames x 4096 (motion 3)
  if M.PUSH_M3[a] then s.t = s.t + m * 32 - 1 end                 -- helper/moves2: 38 / 40 are motion 3 too
  s.t = s.t + 1
  return s
end

-- Reaction rows (main set, GAME DATA): see M.REACT above.
function M.reactRows(s, a, landed, pressed)
  local n = M.REACT[a]
  if a == "hurt" or a == "hurt_2" or a == "trip_end" or a == "hard_land" then
    if s.t >= n then enter(s, "idle") end
  elseif a == "knock" then
    if s.t >= n then enter(s, "knock_air") end
  elseif a == "knock_air" then
    if landed then enter(s, "knock_land") end                    -- row 30, cond 19 (on the ground) -> 31
  elseif a == "knock_land" then
    if s.t >= n then enter(s, "knock_lie") end
  elseif a == "knock_lie" then
    if s.t >= n then enter(s, "knock_getup"); s.blink = M.BLINK_TICKS end   -- row 32 -> 33, action 37
  elseif a == "knock_getup" then
    if s.t >= n then enter(s, "idle"); s.blink = M.BLINK_TICKS end          -- row 33 -> 0, action 37
  elseif a == "launch" then
    if landed then enter(s, "idle"); M.landAction(s) end         -- row 43, cond 19 -> 0, action 12
  elseif a == "lava" then                                        -- [helper/stadium-map] 77 -> 43 (0x80067034)
    if s.t >= n then s.vy = M.LAVA_VY; enter(s, "launch") end
  elseif a == "trip" then
    local ix, iz = trunc(s.vx / 4096), trunc(s.vz / 4096)
    if pressed then enter(s, "jump_start"); M.actionJump(s)      -- row 47, cond 49 -> 8, action 1
    elseif abs(ix) <= M.TRIP_STOP and abs(iz) <= M.TRIP_STOP then enter(s, "trip_end") end   -- cond 32 -> 48
  end
end

-- [helper/stadium-map] Spike lands on a hurting floor (EXE 0x80062508: rows 1-3, only if not already in anim 77).
-- Returns true when the hit starts (the glue then applies Damage(1) and the sound).
function M.lavaHit(s)
  if s.anim == "lava" then return false end
  enter(s, "lava"); s.vx, s.vz, s.vy = 0, 0, 0
  return true
end

-- Landing action 12 (0x80066770): the fall counter +0xFC >= 6 -> hard landing (anim 75; Damage(1) is GMod's fall
-- damage, spikegmod/movement.lua GetFallDamage).
function M.landAction(s)
  if (s.fallCap or 0) >= M.HARD_LAND_TICKS then enter(s, "hard_land") end
end

-- Contacts ignored (EXE 0x80067078..0x800670A4): class D, anim 76 (swim_hurt), dead, or blinking.
function M.protected(s)
  return M.CLASS[s.anim] == 13 or s.anim == "swim_hurt" or (s.blink or 0) > 0
end

local function swimming(s) return s.anim == "swim_idle" or s.anim == "swim" or s.anim == "swim_hurt" end
M.swimming = swimming

-- A hit by a body. dx, dz = unit direction (GMod world x, y) from Spike TOWARD the body. code = the body's knock code
-- (+0x26): 0x100 + idx (hurt / bump), 0x400 + idx (launch), anything else = knock (idx = code & 0xFF).
-- Returns the reaction state entered, or nil when the contact is ignored (M.protected).
function M.react(s, dx, dz, code)
  if M.protected(s) then return nil end
  local fx, fz = trunc(4096 * dx), trunc(4096 * dz)              -- scratch 0x1F800010 / 0x14 (VectorNormalS)
  -- 0x800673F8: a hit while in 27/28 counts +0xEF; the 7th in a row becomes knock 0x202
  if s.anim == "hurt" or s.anim == "hurt_2" then
    local old = s.bumps or 0
    s.bumps = math.min(old + 1, 7)
    if old >= M.BUMP_REPEAT then code = 0x202 end
  else
    s.bumps = 0
  end
  local kind, idx = code - code % 256, code % 256
  s.djYaw = nil
  if swimming(s) then                                            -- class C (0x800675C0 / 0x800677D8)
    enter(s, "swim_hurt")
    s.vx, s.vz = -fx * M.SWIM_KNOCK, -fz * M.SWIM_KNOCK
    s.blink = M.BLINK_TICKS
    return "swim_hurt"
  end
  local function faceTo(x, z) s.face = math.deg(atan2(z, x)) % 360 end
  if kind == 0x100 then
    local sp = M.BUMP_TABLE[idx] or 0
    enter(s, idx < 2 and "hurt" or "hurt_2")
    s.vx, s.vz = -fx * sp, -fz * sp
    faceTo(dx, dz)
    return s.anim
  end
  local row = M.KNOCK_TABLE[idx] or M.KNOCK_TABLE[0]
  local sp, ang = row[1], row[2]
  local c = floor(4096 * math.cos(ang * 2 * math.pi / 4096) + 0.5)   -- rcos 0x8002FC20
  local sn = floor(4096 * math.sin(ang * 2 * math.pi / 4096) + 0.5)  -- rsin 0x8002FB50
  s.vx, s.vz = -trunc(fx * c / 4096) * sp, -trunc(fz * c / 4096) * sp
  s.vy = -sp * sn
  if kind == 0x400 then
    enter(s, "launch"); faceTo(-dx, -dz)
  else
    enter(s, "knock"); faceTo(dx, dz)
  end
  s.fallCap = 0
  return s.anim
end

-- Banana peel (body 0x600, EXE 0x800672B0): anim 47, velocity kept, no damage. The class / blink test (0x80067078)
-- runs before the body is read, so a protected Spike does not trip. Returns true when tripped.
function M.trip(s)
  if M.protected(s) or swimming(s) then return false end         -- GUESS: no trip in water (peels lie on the ground)
  s.djYaw = nil
  enter(s, "trip")
  return true
end

-- Action 1 (0x80065C20): take-off. Horizontal kept (x JUSP1 / 100), vy = (GRAVT + JUMP1) << 7.
function M.actionJump(s)
  s.vx, s.vz = tdiv(s.vx * M.JUSP1, 100), tdiv(s.vz * M.JUSP1, 100)
  s.vy = (M.GRAVT + M.JUMP1) * 128
end

-- Action 4 (0x80065DEC): ground pound drop. Velocity and the tick-start copies zeroed, vy = JUMP4 << 7 (down).
function M.actionPound(s)
  s.vx, s.vz = 0, 0
  s.vy = M.JUMP4 * 128
end

-- Action 0x13 (0x800661D4): double jump. Stick held: horizontal = stick * ((m >> 7) * RUNSP * JUSP3 >> 12) and
-- Spike turns to it (+0x74); released: horizontal kept, facing kept. vy = JUMP3 << 7.
function M.actionDoubleJump(s, st)
  if st.class ~= 0 then
    local lwx, lwz = trunc(4096 * st.dx), trunc(4096 * st.dy)
    s.vx = sra(sra(lwx * st.m, 7) * M.RUNSP * M.JUSP3, 12)
    s.vz = sra(sra(lwz * st.m, 7) * M.RUNSP * M.JUSP3, 12)
    s.djYaw = math.deg(atan2(st.dy, st.dx))
  else
    s.djYaw = s.face
  end
  s.vy = M.JUMP3 * 128
end

-- Hard landing (fall damage). EXE landing handler 0x80066770: on landing, fall counter +0xFC >= 6 -> Damage(1)
-- (0x8005E6F0: HP -1, 60 invulnerable ticks), rumble large 240 x 8, anim 75 (0x4B; anim 24 when landing in 69),
-- voice 9 -> 137 and sound 67 (0x43); else sound 19 (vy > 32) / 18 and a small rumble. The counter (+0xFC) counts
-- consecutive ticks at the falling cap 128 PSX/tick (see M.tick), so only a long fall hurts. A double jump from
-- flat ground lands far below the cap and never hurts. Smallest drop that hurts: M.hurtDropHeight().
M.HARD_LAND_TICKS = 6
M.HARD_LAND_DAMAGE = 1               -- vanilla HP (max 5, Heal 0x8005E794)

function M.hardLanding(s) return (s.fallCap or 0) >= M.HARD_LAND_TICKS end

-- Smallest fall (PSX units, walking off an edge: vy starts at 0) whose landing hurts, run through M.tick's own
-- gravity, clamp and counter. Returns the smallest hurting drop and the largest safe drop.
function M.hurtDropHeight()
  local s = M.new(0)
  s.anim = "fall"
  local fell = 0
  for _ = 1, 200 do
    M.tick(s, {grounded = false})
    local prev = fell
    fell = fell + trunc(s.vy / 4096)
    if M.hardLanding(s) then return prev + 1, prev end
  end
  return nil, fell
end

-- Per-tick displacement in whole PSX units (integrator 0x80063408: +0x30 = +0x120 >> 12 toward 0).
function M.stepInts(s)
  return trunc(s.vx / 4096), trunc(s.vy / 4096), trunc(s.vz / 4096)
end

-- GMod velocity (units/s) for the engine: x, y (horizontal) and z (up).
function M.gmodVelocity(s)
  local ix, iy, iz = M.stepInts(s)
  return ix * M.UPS_PER_PSX_TICK, iz * M.UPS_PER_PSX_TICK, -iy * M.UPS_PER_PSX_TICK
end

-- Vanilla speeds for a stick m, in PSX units per tick (whole units, facing along an axis). For docs and tests.
function M.groundSpeed(m)
  local fx = 4096
  if m >= M.RUN_M then return trunc(targetRun(fx, 0, m) / 4096) end
  return trunc(targetWalk(fx, 0, m) / 4096)
end

-- Ground friction pre-compensation (CHOICE: the engine's WalkMove applies Friction() before moving; we feed it the
-- speed that comes out as the vanilla speed). Source: drop = max(speed, stopspeed) * friction * dt.
function M.unfriction(speed, friction, stopspeed, dt)
  if speed <= 0 then return 0 end
  local k = friction * dt
  if k >= 1 then return speed end
  local s1 = speed / (1 - k)
  if s1 >= stopspeed then return s1 end
  return speed + stopspeed * k
end

-- Which gait the animation should show for this state: "idle", "walk", "jog", "run" or an air/land state name.
function M.animOf(s) return s.anim end

-- Walk/jog anim rate (motion type 3 advances the frame by m * 32 / 4096 per tick, 0x80061DEC): m / 128.
function M.gaitRate(anim, m)
  if anim == "walk" or anim == "jog" or anim == "fly_spin_walk" then return (m or 0) / 128 end   -- 129: motion 3 too
  return 1
end

-- ------------------------------------------------------------------ swimming (helper/moves)
-- Main-set anims 70 swim_idle (tread) / 71 swim (stroke), range class C, turn type 4 (0x800618DC), motion type 12
-- (0x800620BC). research/NOTES.md "Spike moves (vanilla, full)", docs/moves_study.md. MEASURED = fake pool in the
-- research copy (Fossil Field has no water: a level volume rewritten to type 1, logs wt/moves-scratch/sw_*.json).
M.SWIM_SPEED = 21          -- EXE 0x8006219C: target = body direction * 21 PSX/tick; MEASURED +1/tick up to 21
M.SWIM_DASH = 32           -- EXE 0x80062124: jump (R1/R2) held: body direction << 5 = 32 PSX/tick
M.SWIM_RISE = 10           -- EXE 0x800620DC: tread target vy = -0xA000 (up 10/tick); MEASURED rise 10/tick
M.SWIM_ACCEL = 0x1000      -- EXE 0x80066ADC(0x1000): 3-D limiter, 1 PSX/tick per tick
M.SWIM_ENTRY_VY = 14       -- MEASURED-fit: max downward PSX/tick on entering the water (see swimTick)
M.TURN_STEP_SWIM = 0x71    -- EXE 0x80061918: 9.93 deg/tick toward the stick; MEASURED 49.5 deg in 5 ticks
M.PITCH_MAX = 0x300        -- EXE 0x80061958/0x80061974: body pitch target +-0x300 = 67.5 deg
M.PITCH_STEP = 0x20        -- EXE 0x800619A4: pitch moves at most 0x20 (2.8 deg) per tick; MEASURED 32/tick
M.AIR_MAX = 600            -- EXE 0x800613C8: air meter 0x800F4DC8, max 600 ticks = 20 s; MEASURED
M.AIR_REFILL = 15          -- EXE 0x800613D4: +15 per tick near the surface
-- Water zones by the feet's depth under the surface (PSX; GMod measures the surface: spikegmod/movement.lua
-- WaterFeetDepth). Live bug 2026-12-10: the old eye test (waterlevel 3) called Spike "deep" while he floated, so the
-- air drained at the surface and he drowned there.
M.DEEP_FEET = 256          -- EXE 0x80061444 / 0x8006B9F8: deeper than 256 = deep (air drains, deep camera)
M.JUMP_OUT_FEET = 200      -- cond 48 (0x800659AC): jump out within 200 of the surface; MEASURED
M.TREAD_FEET = 156         -- EXE 0x800615C4 (0x9C): buoyancy equilibrium, MEASURED
function M.waterZones(feet)
  return {deep = feet > M.DEEP_FEET, surface = feet <= M.JUMP_OUT_FEET}
end
-- Air: -1 per tick in anims 70/71 when the feet are more than 256 PSX under the surface (EXE 0x80061444; MEASURED);
-- at 0 Damage(5) (EXE 0x800614E0) = death. Warning sound 35 every 25 ticks below 300, every 10 below 150.

local function pitchTarget(class, m, dive, up)
  -- EXE 0x80061920..0x8006198C: no stick: dive -> +0x300, jump held -> -0x300, else 0; stick: dive -> +0x300,
  -- else m * 6 - 0x300 (full stick m 125 -> -18: nearly level; MEASURED pitch -18)
  if class == 0 then
    if dive then return M.PITCH_MAX elseif up then return -M.PITCH_MAX end
    return 0
  end
  if dive then return M.PITCH_MAX end
  return m * 6 - M.PITCH_MAX
end
M.pitchTarget = pitchTarget

-- 3-D limiter 0x80066ADC: move (vx, vy, vz) toward the target by at most `limit` (1/4096 units).
function M.limit3(px, py, pz, tx, ty, tz, limit)
  local dx, dy, dz = tdiv(tx - px, 64), tdiv(ty - py, 64), tdiv(tz - pz, 64)
  local L = floor(sqrt(dx * dx + dy * dy + dz * dz))
  if limit < L * 64 then
    return px + tdiv(dx * limit, L), py + tdiv(dy * limit, L), pz + tdiv(dz * limit, L)
  end
  return tx, ty, tz
end

-- One vanilla tick in the water. inp: stick, jumpHeld, dive (vanilla L3 = GMod crouch), deep (vanilla feet more
-- than 256 under the surface; GMod: eyes under water = waterlevel 3, CHOICE), surface (GMod: not fully submerged,
-- waterlevel 2: the vanilla "near the surface" tests, CHOICE), waterNet (diving allowed). s.jumpPending = new press.
-- Returns "jump" when Spike jumps out of the water (caller leaves the swim), "drown" when the air runs out.
function M.swimTick(s, inp)
  local st = inp.stick or {dx = 0, dy = 0, m = 0, class = 0}
  local m, class = st.m, st.class
  s.m = m
  local pressed = s.jumpPending
  s.jumpPending = false
  local dive = inp.dive and inp.waterNet and true or false     -- Water Net gate: CHOICE (not found in the EXE)
  if (s.blink or 0) > 0 then s.blink = s.blink - 1 end           -- EXE 0x80063580
  local hurt = s.anim == "swim_hurt"
  if hurt and s.t >= M.FRAMES.swim_hurt then enter(s, "swim"); hurt = false end   -- row 76, end -> 71
  if not hurt and s.anim ~= "swim_idle" and s.anim ~= "swim" then   -- entering (0x800657F0): pitch 0, body = facing
    enter(s, "swim_idle"); s.pitch = 0; s.air = s.air or M.AIR_MAX
    -- [helper/swim-entry] the fall speed is cut on entry: vanilla swims from feet 228 under the top and sinks only to
    -- 326 (MEASURED, Stadium pool, docs/stadium.md). With the 1 PSX/tick limiter that needs ~14 PSX/tick downward at
    -- entry. M.SWIM_ENTRY_VY = MEASURED-fit (the EXE line that cuts it is not traced: GUESS mechanism).
    if s.vy > M.SWIM_ENTRY_VY * 4096 then s.vy = M.SWIM_ENTRY_VY * 4096 end
  end
  -- cond 48 (0x800659AC): jump pressed, dive not held, near the surface -> anim 8 + action 1 (jump out)
  if pressed and not inp.dive and inp.surface and not hurt then
    enter(s, "jump_start"); M.actionJump(s); s.pitch = 0
    return "jump"
  end
  -- rows 70/71: cond 64 = no stick and none of the 0x20A buttons (jump, dive) held
  local idle = class == 0 and not inp.jumpHeld and not inp.dive
  if s.anim == "swim_idle" and not idle then enter(s, "swim")
  elseif s.anim == "swim" and idle then enter(s, "swim_idle") end

  -- turn type 4: toward the stick at 0x71, then the pitch (anim 76: turn type 3, none)
  local p = s.pitch or 0
  if not hurt then
    if class ~= 0 then s.face = M.turn(s.face, math.deg(atan2(st.dy, st.dx)), M.TURN_STEP_SWIM) end
    local pt = pitchTarget(class, m, dive, inp.jumpHeld)
    if pt - p > M.PITCH_STEP then p = p + M.PITCH_STEP elseif p - pt > M.PITCH_STEP then p = p - M.PITCH_STEP
    else p = pt end
  end
  s.pitch = p

  -- motion type 12
  local tx, ty, tz = 0, 0, 0
  if s.anim == "swim_idle" then
    if inp.feet then
      -- EXE 0x800620DC + 0x80061540: deeper than 156 the tread rises (target up 10/tick); shallower it sinks back
      -- (+0x2000 per tick on +0x10C, vy halved). Port (CHOICE): target up (feet - 156) / 8 PSX/tick, capped at 10
      -- either way, so the limiter settles on 156 without bouncing.
      local e = trunc((inp.feet - M.TREAD_FEET) / 8)
      if e > M.SWIM_RISE then e = M.SWIM_RISE elseif e < -M.SWIM_RISE then e = -M.SWIM_RISE end
      ty = -e * 4096
    else
      ty = inp.deep and -M.SWIM_RISE * 4096 or 0    -- no surface height given (old callers): hold once not deep
    end
  else
    local a = p * 2 * math.pi / 4096
    local fx, fz = vec4096(s.face)
    local c, sn = math.cos(a), math.sin(a)
    local sp = (inp.jumpHeld and not inp.surface) and M.SWIM_DASH or M.SWIM_SPEED   -- dash only under water
    tx, tz = trunc(fx * c * sp), trunc(fz * c * sp)
    ty = trunc(4096 * sn * sp)
    if inp.surface and ty < 0 then ty = 0 end         -- CHOICE: vanilla sinks Spike back near the surface
  end
  s.vx, s.vy, s.vz = M.limit3(s.vx, s.vy, s.vz, tx, ty, tz, M.SWIM_ACCEL)
  s.ee = true
  s.fallCap = 0

  -- air meter (EXE 0x80061374..0x800614E4)
  if inp.deep then s.air = (s.air or M.AIR_MAX) - 1 else s.air = math.min((s.air or M.AIR_MAX) + M.AIR_REFILL, M.AIR_MAX) end
  s.t = s.t + 1
  if s.air <= 0 then s.air = 0; return "drown" end
  return nil
end

-- Air warning (EXE 0x80061450..0x800614C4): play sound 35 on this tick? (tick = the logic counter)
function M.airWarn(air, tick)
  if air < 150 then return tick % 10 == 0 end
  if air < 300 then return tick % 25 == 0 end
  return false
end

-- Ladder (vanilla climb mode 0x80067CAC, anims 56-60, used on climbable level objects: GMod ladders map here,
-- CHOICE). Vertical speed in PSX/tick from the raw left stick y (up +): EXE 0x80067DD4..0x80067E18:
-- a1 = -ly >> 3 (rounded toward 0), doubled when going down. Up 15/tick max (112.5 u/s), down 32/tick (240 u/s).
function M.climbSpeed(ly)
  local a = -ly
  a = (a < 0) and -floor(-a / 8) or floor(a / 8)
  if a > 0 then a = a * 2 end
  return -a                                              -- up positive
end

-- ------------------------------------------------------------------ Super Hoop (helper/hoop, begin)
-- docs/hoop.md, core/hoop.lua. GAME DATA (set e8_5: ranges entry 8 +0x2CBA0, rows +0x2CC10) and EXE:
--   128-140 ("hoop"): turn type 2 (toward the left stick, 0x155), motion 0 (stand). Entered from idle (main anim 0)
--     by the hoop set's rows: the pose machine (core/hoop.lua poseStep, run by input_sv.lua) names the anim; here
--     inp.hoopPose = that anim (nil = none). Rows that leave 140 through the core: cond 55 (left class walk) -> 2,
--     13 (jog) -> 3, 14 (run) -> 5, 26 (jump pressed) -> 8 + action 1. Pose gone -> idle.
--   141 ("hoop_run"): from walk / jog / run with cond 66 (0x80065B54: hoop state +4 == 1, inp.hoopOn). Turn type 1
--     (0x71 = 9.9 deg/tick toward the left stick, only while it is out), motion 16 (0x80062364): target = facing *
--     RUNSP >> 4 = 63 PSX/tick (MEASURED 63/tick, L_4_hooprun.json) whatever the stick; on a tick with the hoop
--     state's +6 set (inp.hoopFirst: first run tick of this charge) the previous velocity becomes that target too
--     (no limiter ramp) and sound 39 plays (s.hoopDashed: the Move hook tells the server). Rows: 26 jump pressed ->
--     8 + action 1 (horizontal kept: the jump leaves at 63/tick); -66 -> 5 run; 24 (falling) -> 36 fall.
function M.hoopRows(s, a, inp, class, pressed, falling)
  if a == "hoop" then
    local pose = inp.hoopPose
    if not pose then enter(s, "idle") return end
    if pose == 140 then
      if class == 2 then enter(s, "walk")
      elseif class == 4 then enter(s, "jog")
      elseif class == 8 then enter(s, "run")
      elseif pressed then enter(s, "jump_start"); M.actionJump(s) end
    end
  else
    if pressed then enter(s, "jump_start"); M.actionJump(s)
    elseif not inp.hoopOn then enter(s, "run")
    elseif falling then enter(s, "fall") end
  end
end

-- The hoop set's rows run after the main set's (EXE 0x800649D8, main then held gadget): idle + a pose -> "hoop";
-- walk / jog / run + charged -> "hoop_run". Returns the (new) state.
function M.hoopEnter(s, a, inp, before)
  if before == "hoop" or before == "hoop_run" then return s.anim end   -- one row of the hoop set per tick
  if a == "idle" and inp.hoopPose then enter(s, "hoop")
  elseif (a == "walk" or a == "jog" or a == "run") and inp.hoopOn then enter(s, "hoop_run") end
  return s.anim
end

function M.hoopRunTarget(s, fx, fz, inp)
  local tx, tz = sra(fx * M.RUNSP, 4), sra(fz * M.RUNSP, 4)
  if inp.hoopFirst then                    -- the server clears it at once (input_sv.lua HoopDash): one dash
    s.vx, s.vz = tx, tz                     -- +0x114 / +0x11C = target: full speed this tick (EXE 0x800623B8)
    s.hoopDashed = true
  end
  return tx, tz
end

-- A hoop body touched something last tick (EXE 0x80098988..0x80098AE0): velocity += sum of -dir << 5, vy += -0x8000,
-- SetAnim(36) (no blend). vx, vz, vy in 1/4096 PSX per tick (core/hoop.lua step().knock).
function M.hoopKnock(s, vx, vz, vy)
  s.vx, s.vz, s.vy = s.vx + vx, s.vz + vz, s.vy + vy
  s.djYaw = nil
  enter(s, "fall")
  s.fallCap = 0
end
-- (helper/hoop, end)

-- ------------------------------------------------------------------ Sky Flyer (helper/flyer, begin)
-- docs/flyer.md. GAME DATA: set e8_7 (gadget 6) in disc entry 8: frames +0x2E250, ranges +0x2F5B8, rows +0x2F5E8
-- (set table 0x800F4DE0 + 16 * 7). EXE: conds 0x800B0298 + 4c, actions 0x800B03AC + 4a, tuning block 0x800EC010
-- (names from the game's debug menu), the per-tick action of the range byte 6 (0x80062C24..0x80062C60: after the main
-- and the gadget rows). Anims: 128 fly_spin (7 f, motion 0), 129 fly_spin_walk (16 f, motion 3 walk / jog), 130
-- fly_spin_run (10 f, motion 4 run), 131 fly_takeoff (5 f, motion 0, no turn), 132 fly (20 f loop, motion 5, turn
-- type 1), 133 fly_land (11 f, motion 0).
-- Rows (first match wins; X:30 = anim X ended):
--   0:5 -> 128, 3:5 -> 129, 5:5 -> 130 (walk 2 has none), 8/9/10:5 -> 131 action 35, 36:62 -> 131 (no action),
--   54:5 -> 131 action 36;
--   128: -5 -> 0, 30 -> 128, 34 -> 131 action 6;
--   129: -5 -> 0, 30 -> 129, 12 -> 128, 15 -> 130, 34 -> 131 action 6;
--   130: -5 -> 0, 30 -> 130, 12 -> 128, 17 -> 129, 34 -> 131 action 6;
--   131: 30 -> 132;  132: -62 -> 36, 11 -> 21 (ground pound), 19 -> 133, 30 -> 132;  133: 30 -> 0.
-- inp.fly = {spin = right stick state & 0x30 (spinning), sum = |spin sum| (pad +0x1B4), act = activity (+0x1BC,
-- core/gesture.lua activity)} while the flyer is held (spikegmod/input_sv.lua FlyerTick), else nil.
M.FLY = {fly_spin = 128, fly_spin_walk = 129, fly_spin_run = 130, fly_takeoff = 131, fly = 132, fly_land = 133}
M.FRAMES.fly_spin, M.FRAMES.fly_spin_walk, M.FRAMES.fly_spin_run = 7, 16, 10        -- GAME DATA ranges
M.FRAMES.fly_takeoff, M.FRAMES.fly, M.FRAMES.fly_land = 5, 20, 11
M.FLY_T = 1                          -- EXE 0x800EC028: lift ticks (action 7 counter +0x100 < FLY_T -> TOBUP)
M.TOBIM = 200                        -- EXE 0x800EC02C: flying speed factor (motion 5)
M.TOBUP = -1900                      -- EXE 0x800EC044: lift, vy += TOBUP << 7 (-59.375 PSX/tick)
M.TOBJP = -5550                      -- EXE 0x800EC048: action 35 (from a jump), vy = TOBJP << 5 (-43.36)
M.TOBNP = -4440                      -- EXE 0x800EC04C: action 36 (from a double jump), vy = TOBNP << 5 (-34.69)
M.TOBDM = -120                       -- EXE 0x800EC050: every later flying tick vy += TOBDM << 7 (-3.75; gravity +5.41)
M.TOBLT = 2650                       -- EXE 0x800EC054: fall cap TOBLT << 5 = 84800 (20.7 PSX/tick down)
M.FLY_SPIN_FAST = 21                 -- EXE cond 34 (0x800650E8): spinning and |sum| >= 0x15
M.FLY_ACT = 0x321                    -- EXE cond 62 (0x80064E6C) / action 7 (0x80065F70): activity 801
M.FLY_QUIET = 7                      -- EXE 0x80065F54: (sum + 7) & 0xFFFF < 15, i.e. |sum| <= 7
M.FLY_SEQ = {fly_spin = "fly_spin", fly_spin_walk = "fly_spin_walk", fly_spin_run = "fly_spin_run",
             fly_takeoff = "fly_takeoff", fly = "fly", fly_land = "fly_land"}   -- builder/apeexport.py NAMES
M.FLY_LOOP = {fly_spin = true, fly_spin_walk = true, fly_spin_run = true, fly = true}   -- rows X:30 -> X

local function flyCond(f, c)
  if c == 5 then return f.spin == true end                                        -- 0x800650D8
  if c == 34 then return f.spin == true and (f.sum or 0) >= M.FLY_SPIN_FAST end   -- 0x800650E8
  if c == 62 then return f.spin == true or (f.act or 0) >= M.FLY_ACT end           -- 0x80064E6C
  return false
end
M.flyCond = flyCond

-- Action 6 (0x80065E9C): ground take-off. Counter +0x100 = 0, vy = 0, SetRumble(1, 255, 20).
function M.flyerTakeoff(s)
  s.flyN, s.vy = 0, 0
  s.flyRumble = "flyer_takeoff"
end
-- Actions 35 / 36 (0x80065FC8 / 0x80065FF0): take-off from a jump / double jump. Counter = FLY_T (no lift tick),
-- vy = TOBJP << 5 / TOBNP << 5. No rumble.
function M.flyerAirStart(s, action)
  s.flyN = M.FLY_T
  s.vy = (action == 35 and M.TOBJP or M.TOBNP) * 32
end
-- Action 7 (0x80065ED4), every tick of 131 and 132, after the rows (gravity was added at the tick start):
-- counter < FLY_T: vy += TOBUP << 7, SetRumble(1, 140, 5); else vy += TOBDM << 7, then vy = min(vy, cap) with
-- cap = TOBLT << 5, or 0 when |sum| <= 7 and activity < 801 (stick quiet: no sinking; in 132 cond 62 has already
-- sent Spike to 36 then, so only 131 can see it), SetRumble(1, 80, 5). The counter +1 (s16; kept at FLY_T here).
function M.flyerAction7(s, f)
  local n = s.flyN or 0
  s.flyN = math.min(n + 1, M.FLY_T)
  if n < M.FLY_T then
    s.vy = s.vy + M.TOBUP * 128
    s.flyRumble = "flyer_lift"
    return
  end
  s.vy = s.vy + M.TOBDM * 128
  local cap = M.TOBLT * 32
  if (f.sum or 0) <= M.FLY_QUIET and (f.act or 0) < M.FLY_ACT then cap = 0 end
  if cap < s.vy then s.vy = cap end
  s.flyRumble = "flyer_glide"
end

-- Motion 5 (0x80061E80): target = (left m * left stick world vector * TOBIM) >> 10 (1/4096 PSX per tick), the stick's
-- direction (not the facing), then the limiter. Full stick: 127 * 4096 * 200 >> 10 = 101600 = 24.8 PSX/tick.
function M.flyTarget(lwx, lwz, m)
  return sra(m * lwx * M.TOBIM, 10), sra(m * lwz * M.TOBIM, 10)
end

-- The flyer set's rows for the anims 128-133 (main rows have none for them).
function M.flyerRows(s, a, inp, class, m, landed)
  local f = inp.fly
  if not f then                                    -- CHOICE: the flyer was put away mid-move (vanilla: n/a)
    enter(s, (a == "fly_takeoff" or a == "fly") and "fall" or "idle")
    return
  end
  local ended = s.t >= M.FRAMES[a] * (a == "fly_spin_walk" and 4096 or 1)
  if a == "fly_spin" or a == "fly_spin_walk" or a == "fly_spin_run" then
    if not flyCond(f, 5) then enter(s, "idle")
    elseif ended then enter(s, a)
    elseif a ~= "fly_spin" and class == 0 then enter(s, "fly_spin")                     -- cond 12
    elseif a == "fly_spin_walk" and m >= M.RUN_M then enter(s, "fly_spin_run")          -- cond 15
    elseif a == "fly_spin_run" and m >= 1 and m <= 123 then enter(s, "fly_spin_walk")   -- cond 17
    elseif flyCond(f, 34) then enter(s, "fly_takeoff"); M.flyerTakeoff(s) end            -- action 6
  elseif a == "fly_takeoff" then
    if ended then enter(s, "fly") end
  elseif a == "fly" then
    if not flyCond(f, 62) then enter(s, "fall")
    elseif inp.l3 and class == 0 then enter(s, "pound_start")                         -- cond 11
    elseif landed then enter(s, "fly_land")                                           -- cond 19
    elseif ended then enter(s, "fly") end
  elseif a == "fly_land" then
    if ended then enter(s, "idle") end
  end
end

-- The flyer set's rows from the main anims (run after the main set's rows, on the anim they left). Returns the state.
function M.flyerEnter(s, a, inp, pre)
  local f = inp.fly
  if not f or M.FLY[pre] then return s.anim end
  if a == "idle" and flyCond(f, 5) then enter(s, "fly_spin")
  elseif a == "jog" and flyCond(f, 5) then enter(s, "fly_spin_walk")
  elseif a == "run" and flyCond(f, 5) then enter(s, "fly_spin_run")
  elseif (a == "jump_start" or a == "jump") and flyCond(f, 5) then enter(s, "fly_takeoff"); M.flyerAirStart(s, 35)
  elseif a == "fall" and flyCond(f, 62) then enter(s, "fly_takeoff")
  elseif a == "djump" and flyCond(f, 5) then enter(s, "fly_takeoff"); M.flyerAirStart(s, 36) end
  return s.anim
end
-- (helper/flyer, end)

-- ------------------------------------------------------------------ slopes, walls, pushing, ledges, bars (helper/moves2, begin)
-- docs/moves2.md has the evidence. EXE = static disassembly of research/captures/fossil_field_ram1.bin (all.asm),
-- GAME DATA = disc entry 8 range table +0x2745C / transition rows +0x276CC.
--
-- Slopes (EXE 0x800623D8..0x80062838, run after the motion target, before the acceleration limiter, only while Spike
-- stands on the ground, y >= ground height +0x12C): +0x104 / +0x106 = ground gradient x / z from the ground probe
-- 0x800433B0 (512 = 45 deg; the floor normal is normalize(-g104, 512, -g106) in PSX y-down axes, so (g104, g106)
-- points downhill). Per axis the target is scaled by 512 / sqrt(g^2 + 512^2) (0x8006244C, 0x800624A4). Then, by
-- the surface row (scratch 0x1F8003F8 >> 1 & 7; table 0x800AEF60, 16-byte rows {fast, slow, +8, A, C, E}):
--   rows 0-5: when +0xEE is clear, or |g| > row.E on either axis: limiter(row.slow), +0xEE cleared, target += g * 56
--             (0x80062734..0x80062790; the push only acts inside the slow limit: no free sliding on row 0).
--   rows 6/7 (no control): limiter(0) twice around the push = the previous velocity is kept (0x8006263C..0x800626BC).
--   Wall bump 0x800668A0 when (+0xE0 & 0x04000000 or +0xEC != -1) and class not A / C and |g| > row.A
--   (0x80062798..0x8006282C), always on rows 6/7 (class not A).
M.SURFACE = {[0] = {fast = 49152, slow = 16384, a = 4096, e = 4096},   -- GAME DATA/EXE table 0x800AEF60 (RAM)
             {fast = 49152, slow = 16384, a = 2048, e = 2048},
             {fast = 49152, slow = 16384, a = 512, e = 512},
             {fast = 49152, slow = 16384, a = 512, e = 512},
             {fast = 8192, slow = 4096, a = 512, e = 256},
             {fast = 4096, slow = 2048, a = 512, e = 256},
             {fast = 0, slow = 0, a = 0, e = 0, slide = true},
             {fast = 0, slow = 0, a = 0, e = 0, slide = true}}
M.SLOPE_ONE = 512                    -- EXE 0x800623F4: gradient unit (512 = tan 45 deg)
M.SLOPE_PUSH = 56                    -- EXE 0x80062688: target += g * 7 << 3
-- GMod: the ground's normal -> the vanilla gradient (PSX x = GMod x, PSX z = GMod y; downhill = normal's horizontal).
function M.gradient(nx, ny, nz)
  if not nz or nz <= 0 then return 0, 0 end
  local function c(v) v = trunc(M.SLOPE_ONE * v / nz); if v > 32767 then v = 32767 elseif v < -32768 then v = -32768 end return v end
  return c(nx), c(ny)
end

-- Wall bump 0x800668A0 (sound 43 at 0x80066900): vy < 0 -> 0; facing . (-g104, 512, -g106)/|..| > 0 (facing uphill,
-- into the steep face) -> anim 47 (trip) and the target / 4, else anim 66 (wall_stop) and the target / 2 (shifts
-- rounded toward 0); +0xEE cleared. ux, uz = the face's uphill horizontal direction (GMod x / y, any length).
function M.wallBump(s, ux, uz, tx, tz)
  if s.vy < 0 then s.vy = 0 end
  local fx, fz = vec4096(s.face)
  s.djYaw = nil
  if fx * ux + fz * uz > 0 then
    enter(s, "trip"); tx, tz = trunc(tx / 4), trunc(tz / 4)
  else
    enter(s, "wall_stop"); tx, tz = trunc(tx / 2), trunc(tz / 2)
  end
  s.ee = false
  s.bumped = true                    -- the glue plays sound 43 (spike_wall_bump) once
  return tx, tz
end

-- inp.ground = {gx, gz, row} (gradient under Spike, surface row; GMod: row 0 = CHOICE, no surface types),
-- inp.bump = {ux, uz} (GMod: Spike walked into a face steeper than row.A, CHOICE mapping of the +0xE0 / +0xEC test).
function M.slopeStep(s, inp, tx, tz, onGround)
  local g = inp.ground
  if not onGround or AIR[s.anim] then return tx, tz end
  local row = M.SURFACE[(g and g.row) or 0] or M.SURFACE[0]
  local gx, gz = g and g.gx or 0, g and g.gz or 0
  if gx ~= 0 then tx = tdiv(tx * 512, floor(sqrt(gx * gx + 512 * 512))) end
  if gz ~= 0 then tz = tdiv(tz * 512, floor(sqrt(gz * gz + 512 * 512))) end
  if row.slide then
    -- [helper/stadium-map] rows 6 / 7 (EXE 0x8006262C..0x800626C4): no stick control (limiter(0): the previous
    -- velocity), the wall bump unless the anim is class A (0x80062650; Spike lands in 66 wall_stop and keeps it),
    -- the previous velocity halved while rising (vy < 0, 0x80062668), then + g * 56 per tick. MEASURED (Stadium
    -- slide, research copy s8): vz +3.5 PSX/tick every tick (g 256 on the 1:2 ramp: 256 * 56 / 4096) up to the
    -- per-axis clamp 64, anim 66 all the way down; the old reading "the push is undone" did not match the game.
    tx, tz = s.vx, s.vz
    -- bump direction not traced: (0, 0) always gives 66 (wall_stop), the anim MEASURED on the slide (GUESS: a trip
    -- 47 when facing up the slide was not seen)
    if M.CLASS[s.anim] ~= 10 then tx, tz = M.wallBump(s, 0, 0, tx, tz) end
    if s.vy < 0 then tx, tz = trunc(tx / 2), trunc(tz / 2) end
    tx, tz = tx + gx * M.SLOPE_PUSH, tz + gz * M.SLOPE_PUSH
  elseif (not s.ee) or abs(gx) > row.e or abs(gz) > row.e then
    tx, tz = M.limit(s.vx, s.vz, tx, tz, row.slow)
    s.ee = false
    tx, tz = tx + gx * M.SLOPE_PUSH, tz + gz * M.SLOPE_PUSH
  end
  local b = inp.bump
  if b and M.CLASS[s.anim] ~= 10 and M.CLASS[s.anim] ~= 12 then tx, tz = M.wallBump(s, b.ux, b.uz, tx, tz) end
  return tx, tz
end

-- Pushing (GAME DATA rows, anims 38-42; EXE conds): from jog / run (rows 3 / 4 / 5 / 7) cond 21 (0x800653C0: the
-- contact word +0x50 >> 28 == 0xA, its & 0xF000 not 0x3000 / 0x9000, and the contact normal (scratch 0x1F800000 / +4)
-- . facing < -0xDDB000, i.e. facing into the wall within 30 deg) -> 38 with action 10 (0x8006611C: the turn target =
-- -normal). Turn type 10 (0x80061B34): the target snapped to the nearest world axis (|c| >= 0x800 -> +-0x1000) and
-- the facing set to it every tick. Rows:
--   38 push_start (5 f, motion 3): jump -> 8 + action 1; no stick -> 0; end -> 39
--   39 push_contact (1 f): cond 22 (+0x53 & 0xF == 8: the contact is a movable block) -> 40; cond 23 (not) -> 41
--   40 push_begin (10 f, motion 3): -22 -> 0; no stick -> 0; jump -> 8; end -> 42
--   41 push_wall (23 f loop, motion 0, an immovable wall): no stick -> 0; cond 37 (stick back) -> 0; cond 41 (stick
--      more than 45 deg sideways) -> 0; jump -> 8
--   42 push (55 f loop, motion 11: target = facing * m / 8 while the stick is out, 0x80062044; class 7): -22 -> 0;
--      no stick -> 0; cond 41 -> 0; cond 37 -> 0; jump -> 8
-- GMod (CHOICE): a wall = a surface the hull touches that GMod cannot stand on; pushable = an unfrozen physics prop
-- under the mass limit (spikegmod/moves2.lua). Turn type 10 snaps to the touched face's -normal, not the world axes
-- (GMod props are rotated; on world-aligned walls it is the same axis).
M.COS30 = 0xDDB                      -- EXE 0x80065420: -0xDDB000 in 4096^2 units
M.COS45 = 0xB50                      -- EXE conds 37 / 41 / 65 (0x80064F70, 0x8006577C, 0x80064F3C)
M.FRAMES.push_start, M.FRAMES.push_contact, M.FRAMES.push_begin = 5, 1, 10     -- GAME DATA ranges 38 / 39 / 40
M.FRAMES.push_wall, M.FRAMES.push = 23, 55                                     -- 41 / 42
M.FRAMES.wall_stop, M.FRAMES.wall_stop_end = 1, 28                             -- 66 / 67
M.FRAMES.ledge_hang, M.FRAMES.ledge_climb = 29, 20                             -- 14 / 15
M.FRAMES.bar_grab, M.FRAMES.bar_hang, M.FRAMES.bar_hang_2 = 20, 29, 29         -- 61 / 62 / 63
M.FRAMES.bar_move, M.FRAMES.bar_move_2 = 17, 18                                -- 64 / 65
-- range flags >> 28 (GAME DATA): 38-41 class 0, 42 class 7, 66 class A, 67 class 0, 14 / 15 class 6, 61-65 class 0
M.CLASS.push_start, M.CLASS.push_contact, M.CLASS.push_begin, M.CLASS.push_wall, M.CLASS.push = 0, 0, 0, 0, 7
M.CLASS.wall_stop, M.CLASS.wall_stop_end, M.CLASS.ledge_hang, M.CLASS.ledge_climb = 10, 0, 6, 6
M.CLASS.bar_grab, M.CLASS.bar_hang, M.CLASS.bar_hang_2, M.CLASS.bar_move, M.CLASS.bar_move_2 = 0, 0, 0, 0, 0
M.PUSH = {push_start = 38, push_contact = 39, push_begin = 40, push_wall = 41, push = 42}
-- motion 3 anims advance m * 32 / 4096 frames per tick (EXE 0x80061DEC, the walk rule): s.t counts frames x 4096
M.PUSH_M3 = {push_start = true, push_begin = true}
M.BAR = {bar_grab = 61, bar_hang = 62, bar_hang_2 = 63, bar_move = 64, bar_move_2 = 65}
M.MV2 = {wall_stop = 66, wall_stop_end = 67, ledge_hang = 14, ledge_climb = 15}
for k, v in pairs(M.PUSH) do M.MV2[k] = v end
for k, v in pairs(M.BAR) do M.MV2[k] = v end

-- cond 21 on a GMod wall {nx, ny} (unit horizontal normal, GMod x / y, pointing out of the wall)
function M.cond21(s, wall)
  if not wall then return false end
  local fx, fz = vec4096(s.face)
  return trunc(4096 * wall.nx) * fx + trunc(4096 * wall.ny) * fz < -M.COS30 * 4096
end

-- Pad +0x74 / +0x76 (stick world vector . / x the facing, 4096 units) and the stick conds that use them.
local function stickRel(s, st)
  local fx, fz = vec4096(s.face)
  local lx, lz = trunc(4096 * (st.dx or 0)), trunc(4096 * (st.dy or 0))
  return trunc((lx * fx + lz * fz) / 4096), trunc((lx * fz - lz * fx) / 4096)
end
function M.stickBack(s, st) local d = stickRel(s, st); return d < -M.COS45 and st.class ~= 0 end     -- cond 37
function M.stickFwd(s, st) local d = stickRel(s, st); return d >= M.COS45 + 1 and st.class ~= 0 end  -- cond 65
function M.stickSide(s, st) local _, x = stickRel(s, st); return abs(x) > M.COS45 end                 -- cond 41

-- Entering a push from jog / run (called first among the rows of those anims; row 3 tests the fall first).
function M.pushFrom(s, a, inp, falling)
  if not (a == "run" or (a == "jog" and not falling)) then return false end
  if not M.cond21(s, inp.wall) then return false end
  enter(s, "push_start")
  s.pushYaw = math.deg(atan2(-inp.wall.ny, -inp.wall.nx)) % 360   -- action 10: -normal (turn type 10, CHOICE: no axis snap)
  return true
end

-- Ledge (EXE): anim 14 is only set by the climb mode 0x80067CAC at the top of a climbable whose collision type is 0x3B
-- (+0xBA == 1, set by 0x80066E28 from the prims at 0x80074F70 / 0x80089ED4): climbing past y < top limit (+0xB6 -
-- +0xBE) -> mode 0 (0x8007B374(0)), velocity 0, y = limit - 256 (feet 256 PSX = 64 u higher), SetAnim(14). Rows (GAME
-- DATA): 14: jump pressed (26) -> 15; stick forward (65) -> 15; stick back (37) -> 36 fall + action 20; cond 61
-- (0x80064E04: the ground 128 PSX behind Spike, pos - facing >> 5, is less than 256 below him) -> 15; else loop.
-- 15 (20 f) -> 0. Both motion 0, turn 3; the anims carry the body (root 233 PSX lower and 63 back in 14, up to the
-- standing pose at the end of 15): the object position stays on the ledge top. Action 20 (0x800662DC): position -=
-- facing >> 5 (128 PSX back), y += 256 (down), velocity 0. GMod: the grab itself is a CHOICE (spikegmod/moves2.lua).
M.LEDGE_RAISE = 256                  -- EXE 0x80067F5C: y = limit - 0x100
M.LEDGE_DROP_BACK, M.LEDGE_DROP_DOWN = 128, 256                     -- EXE action 20 (0x800662F4..0x8006633C)
M.LEDGE_BEHIND = 128                 -- EXE cond 61: pos - facing >> 5 (4096 >> 5 = 128)
function M.ledgeGrab(s)
  enter(s, "ledge_hang")
  s.vx, s.vy, s.vz = 0, 0, 0
  s.djYaw, s.fallCap = nil, 0
end

-- Rows of the moves2 main-set states (called from M.tick's row chain). Returns nothing; may set s.ledgeDrop.
function M.moves2Rows(s, a, inp, st, pressed)
  local class = st.class
  local function jump() enter(s, "jump_start"); M.actionJump(s) end
  local w = inp.wall
  local pushable = w and w.pushable and true or false
  if a == "push_start" then
    if pressed then jump() elseif class == 0 then enter(s, "idle")
    elseif s.t >= M.FRAMES.push_start * 4096 then enter(s, "push_contact") end
  elseif a == "push_contact" then
    if pushable then enter(s, "push_begin") else enter(s, "push_wall") end
  elseif a == "push_begin" then
    if not pushable or class == 0 then enter(s, "idle") elseif pressed then jump()
    elseif s.t >= M.FRAMES.push_begin * 4096 then enter(s, "push") end
  elseif a == "push_wall" then
    if class == 0 or M.stickBack(s, st) or M.stickSide(s, st) then enter(s, "idle") elseif pressed then jump() end
  elseif a == "push" then
    if not pushable or class == 0 or M.stickSide(s, st) or M.stickBack(s, st) then enter(s, "idle")
    elseif pressed then jump() end
  elseif a == "wall_stop" then
    local ix, iz = trunc(s.vx / 4096), trunc(s.vz / 4096)
    if pressed then jump()                                                        -- cond 49 -> 8, action 1
    elseif abs(ix) <= M.TRIP_STOP and abs(iz) <= M.TRIP_STOP then enter(s, "wall_stop_end") end   -- cond 32 -> 67
  elseif a == "wall_stop_end" then
    if class ~= 0 then enter(s, "idle") elseif pressed then jump()
    elseif s.t >= M.FRAMES.wall_stop_end then enter(s, "idle") end
  elseif a == "ledge_hang" then
    if pressed or M.stickFwd(s, st) then enter(s, "ledge_climb")
    elseif M.stickBack(s, st) then enter(s, "fall"); s.vx, s.vy, s.vz = 0, 0, 0; s.ledgeDrop = true   -- action 20
    elseif inp.groundBehind then enter(s, "ledge_climb") end
  elseif a == "ledge_climb" then
    if s.t >= M.FRAMES.ledge_climb then enter(s, "idle") end
  end
end

-- Motion target of the moves2 states (nil = not one of them). dotOld = pad +0x1B0 (stick . facing before the turn).
function M.moves2Target(s, a, st, dotOld)
  if a == "push_start" or a == "push_contact" or a == "push_begin" then            -- motion 3
    local fx, fz = vec4096(s.face)
    if st.class ~= 0 and dotOld > 0 then return targetWalk(fx, fz, st.m) end
    return 0, 0
  elseif a == "push" then                                                          -- motion 11 (0x80062044)
    local fx, fz = vec4096(s.face)
    if st.class ~= 0 then return tdiv(fx * st.m, 8), tdiv(fz * st.m, 8) end
    return 0, 0
  elseif a == "wall_stop" then s.ee = false; return 0, 0                           -- motion 6
  elseif a == "wall_stop_end" then                                                 -- motion 1 (slide)
    s.ee = false
    return tdiv(s.vx * 4000, 4096), tdiv(s.vz * 4000, 4096)
  elseif a == "push_wall" or a == "ledge_hang" or a == "ledge_climb" then return 0, 0   -- motion 0
  end
  return nil
end

-- Bars: Spike mode 6 (0x800681E4), entered by 0x80060E68 when a bar prim touched him (+0xE0 & 4, set by 0x80066E8C)
-- and he is not rising (+0x34 >= 0). Mode start 0x8007B664: SetAnim(61); the bar's ends P0 (+0xC0) / P1 (+0xC6)
-- (both 256 PSX below the bar line: hang height), +0xCC = t = |pos-P1| * 4096 / (|pos-P0| + |pos-P1|) (P0's weight),
-- +0xD0 = unit(P1 - P0), +0xCE = |P1 - P0|. Each tick: velocity 0; position x / y / z eased halfway to P0*t + P1*(1-t)
-- (>> 12); frame + 1; with the left stick the facing turns toward it at 0x155 (0x800683DC); anim 62 + stick -> 64,
-- 63 + stick -> 65; in 64 / 65 t -= ((facing . D) / L) * m >> 15 (= m * cos / 8 PSX per tick along the bar, the walk
-- rule); t clamped 0..4096; rows 61 -> 62, 64 -> 63, 65 -> 62 at their end, 62 / 63 loop. Jump pressed (and not in 61):
-- SetAnim(53) (double jump start), horizontal = facing << 4 (16 PSX/tick) with the stick out else 0, vy = -64 PSX/tick
-- (0xFFFC0000), mode 0. Bar contact gone: mode 0 and SetAnim(36) (fall).
M.BAR_HANG = 256                     -- EXE 0x80066EA4: the ends are stored 0x100 below the bar
M.BAR_REACH = 64                     -- EXE 0x80076EE4 / 0x80077060: within 0x40 of the bar line (and +-0x40 in height)
M.BAR_JUMP_VY, M.BAR_JUMP_FWD = -64, 16   -- EXE 0x800685B4 / 0x80068590
function M.barGrab(s, t)
  enter(s, "bar_grab")
  s.vx, s.vy, s.vz = 0, 0, 0
  s.barT = math.max(0, math.min(4096, floor(t or 2048)))
  s.djYaw, s.fallCap = nil, 0
end

-- One tick on a bar. inp = {stick, bar = {dx, dz (unit P0 -> P1, GMod x / y), len (PSX)}, contact (bool)}.
-- Returns "jump" (left with the bar jump: s is in djump_start), "drop" (contact gone: fall) or nil.
function M.barTick(s, inp)
  local st = inp.stick or {dx = 0, dy = 0, m = 0, class = 0}
  local m = st.m
  s.m = m
  local pressed = s.jumpPending
  s.jumpPending = false
  if (s.blink or 0) > 0 then s.blink = s.blink - 1 end
  s.vx, s.vy, s.vz = 0, 0, 0
  if m ~= 0 then s.face = M.turn(s.face, math.deg(atan2(st.dy, st.dx)), M.TURN_STEP) end
  local a = s.anim
  local d = 0
  if a == "bar_hang" and m ~= 0 then enter(s, "bar_move")
  elseif a == "bar_hang_2" and m ~= 0 then enter(s, "bar_move_2")
  elseif (a == "bar_move" or a == "bar_move_2") and inp.bar then
    local fx, fz = vec4096(s.face)
    local Dx, Dz = trunc(4096 * inp.bar.dx), trunc(4096 * inp.bar.dz)
    local L = math.max(1, floor(inp.bar.len))
    d = tdiv(fx * Dx + fz * Dz, L)
    d = sra(d * m, 15)
  end
  local t = (s.barT or 2048) - d
  if t < 0 then t = 0 elseif t > 4096 then t = 4096 end
  s.barT = t
  a = s.anim
  local n = M.FRAMES[a]
  if s.t >= n then                                           -- rows (cond 30 = the anim ended; M.tick's timing)
    if a == "bar_grab" or a == "bar_move_2" then enter(s, "bar_hang")
    elseif a == "bar_move" then enter(s, "bar_hang_2")
    else s.t = 0 end                                          -- 62 / 63 loop
  end
  if pressed and s.anim ~= "bar_grab" then
    enter(s, "djump_start")
    local fx, fz = vec4096(s.face)
    if st.class ~= 0 then s.vx, s.vz = fx * M.BAR_JUMP_FWD, fz * M.BAR_JUMP_FWD end
    s.vy = M.BAR_JUMP_VY * 4096
    s.djYaw = s.face
    s.t = 0
    return "jump"
  end
  if not inp.contact then enter(s, "fall"); s.t = 0; return "drop" end
  s.t = s.t + 1
  return nil
end
-- (helper/moves2, end)

-- [helper/race] A dash zone took Spike (EXE 0x80066EEC -> 0x80061078): facing = yaw, velocity = 32 PSX/tick that way
-- at once, anim 6 for DASH_TICKS ticks. (The dash sound 39 is played by whoever made the dash: Spike Race's client.)
function M.dashStart(s, yaw)
  s.face = yaw % 360
  local fx, fz = vec4096(s.face)
  s.vx, s.vz = fx * M.DASH_START, fz * M.DASH_START
  s.djYaw, s.pitch = nil, nil
  enter(s, "dash")
end

return M
