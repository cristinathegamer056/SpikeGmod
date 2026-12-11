-- Ape Escape's Super Hoop (gadget index 4), pure Lua (no GMod API). docs/hoop.md has the study.
-- Source: static disassembly of the RAM captures (build/archive/controlsstudy-scratch/all.asm, SCUS-94423): the hoop's
-- per-tick fn 0x800986E0 and draw fn 0x80098DD0 (switch 0x80063CC4), its state block 0x800F5120 (shared by all
-- gadgets), the hoop set's ranges / rows (disc entry 8 +0x2CBA0 / +0x2CC10, GAME DATA) and the conds they use; checked
-- against one research-copy trace (build/archive/gadgetsstudy-scratch/L_4_hooprun.json, MEASURED 2026-12-09).
-- Glue: spikegmod/input_sv.lua (server tick, hit tests, NW vars), core/movement.lua (hoop block: anims 128-141 as core
-- states "hoop" / "hoop_run"), weapons/spike_hoop.lua (draws, sounds).
--
-- Units: PSX world units, 1 tick = 1/30 s, angles 4096 = 360 deg. GMod = PSX x 0.25.
-- Tags: EXE / GAME DATA / MEASURED / GUESS / CHOICE.
local M = {}

local floor, abs = math.floor, math.abs
local function trunc(x) if x < 0 then return -floor(-x) end return floor(x) end
local function sra(x, n) return floor(x / 2 ^ n) end
M.trunc = trunc

-- ------------------------------------------------------------------ charge (state block 0x800F5120)
-- +4 state (0 charging, 1 charged), +6 "first" (set on 0 -> 1, read and cleared by motion 16), +8 counter c,
-- +0xC/+0x10/+0x14 the three hit bodies of the last tick, +0x18/+0x1C the hoop's draw offset, +0x20/+0x22 the
-- handles of the looped sounds 44 / 45.
M.CHARGE_ON = 0x141      -- EXE 0x8009884C (slti 0x141): the OLD counter >= 321 -> state 1
M.CHARGE_LOSS = 8        -- EXE 0x80098894: c = max(c + |spin sum| - 8, 0) every allowed tick in state 0
M.DECAY = 3              -- EXE 0x80098B38: c - 3 per tick in state 1; below 0 -> state 0
M.HIT_LOSS = 0x3C        -- EXE 0x800989D4: c - 60 per body that touched something
M.KNOCK = 32             -- EXE 0x800989C0: Spike's velocity -= body direction << 5 (unit 4096 -> 32 PSX/tick)
M.KNOCK_UP = 0x8000      -- EXE 0x80098AD0: Spike +0x124 += -0x8000 (8 PSX/tick up), then SetAnim(36) (fall)
M.BODIES = 3             -- EXE 0x80098BB8 / C60 / D08: three bodies a tick, list 6 (0x80071E44)
M.BODY_SPIN = 256        -- EXE 0x80098BBC: angle = logic tick 0x800EC350 << 8 (22.5 deg / tick)
M.BODY_STEP = 0x514      -- EXE 0x80098C64: + 0x514 (114.3 deg) for the next body
M.BODY_UP = 0x80         -- EXE 0x80098C24: y = Spike y - 0x80 (128 PSX = 32 u above his feet)
M.BODY_R = 0x80          -- EXE 0x80098C34: body +0x20 = 0x80 = radius 128 PSX (32 u; NOTES "type-6 event": +0x20 radius)
M.BODY_ATTACK = 0x12     -- EXE 0x80098C3C: +0x24 = 0x12: & 0xF0 = 0x10 -> the monkey's flinch (0x800420C4), HP -300
M.BODY_CODE = 0x201      -- EXE 0x80098C44: +0x26 = 0x201 (second word; meaning GUESS: knock code if it hit Spike)
M.OFFSET_SHIFT = 13      -- EXE 0x8009881C: offset = (stick world unit * strength) >> 13 (up to 63 PSX)
M.VOL_BASE, M.VOL_STEP, M.VOL_FULL = 0x200, 8, 0x1000   -- EXE 0x80098B5C: 0x80087BA4(44, h, 0x200 + 8 c, 0x1000);
                                                         -- 0x800A119C clamps to 0x1000 = full volume
M.RUMBLE_MAX = 120       -- EXE 0x80098B6C..0x80098BA0: SetRumble(1, min(trunc(256 c / 320), 120), 2)
M.RUMBLE_TICKS = 2
M.RING_SPIN = 250        -- EXE 0x80098EA4..0x80098F18: ring = bone 0 x RotY(250 x tick) (0x80014750)
M.RING_SCALE = 1024      -- EXE 0x80098F30: x ScaleMatrix(0x1000 + 4 c) = 1 + c / 1024
M.HOOP_R, M.RING_R = 85, 155   -- GAME DATA: item 4 / item 12 radius (PSX)

-- 0x8007CA48 (EXE): the hoop works only with HP > 0, not in game modes 5 / 6 / 0xB and not in Spike anims 14 / 15
-- (ledge), 27-33 (hurt / knock-down), 47 / 48 (trip), 66 / 67 (wall stop). Movement core names of those:
M.NO_USE = {hurt = true, hurt_2 = true, knock = true, knock_air = true, knock_land = true, knock_lie = true,
            knock_getup = true, trip = true, trip_end = true}
-- EXE 0x800988E4 / 0x80098AE4: anims 49-51 (crawl hide) -> gadget hidden (0x8007CD0C(0)); in state 1 also c = 0.
M.HIDE = {hide_start = true, hide = true, hide_end = true}

function M.allowed(alive, anim)
  return alive == true and not M.NO_USE[anim or ""]
end

function M.new()
  return {st = 0, first = false, c = 0, ox = 0, oz = 0, hidden = false, snd = {charged = false, run = false},
          pose = nil, poseT = 0, serial = 0}
end

-- PSX rsin / rcos (4096 = 1.0), rounded.
local function rcos(a) return floor(4096 * math.cos(a * 2 * math.pi / 4096) + 0.5) end
local function rsin(a) return floor(4096 * math.sin(a * 2 * math.pi / 4096) + 0.5) end
M.rcos, M.rsin = rcos, rsin

-- The three bodies of a tick (EXE 0x80098BB8..0x80098DAC): world offsets from Spike's feet in PSX units (x, y = GMod
-- world x / y; up), the body's unit direction (4096 = 1.0) and its radius. c = the counter after this tick's decay.
function M.bodies(tick, c)
  local out = {}
  for k = 0, M.BODIES - 1 do
    local a = (tick * M.BODY_SPIN + k * M.BODY_STEP) % 4096
    local cs, sn = rcos(a), rsin(a)
    out[#out + 1] = {x = sra(cs * c, 14), y = sra(sn * c, 14), up = M.BODY_UP, r = M.BODY_R, cx = cs, cy = sn}
  end
  return out
end

-- Is a body touching a monkey / player body? [helper/hitshape] The vanilla flat test of a kind-6 body (EXE 0x80078088
-- at 0x80078338; was a 3-D sphere test): horizontal distance < b.r + tg.r and vertical gap from the target's centre
-- < b.r + tg.halfH (monkey: +0x44 radius, centre and half extent = half its +0x46 height; tg.halfH defaults to tg.r).
-- All in GMod units.
function M.touches(b, tg)
  local h = math.sqrt((b.x - tg.x) ^ 2 + (b.y - tg.y) ^ 2)
  return h < b.r + tg.r and math.abs(b.z - tg.z) < b.r + (tg.halfH or tg.r)
end

-- One hoop tick (EXE 0x800986E0). inp = {allowed (0x8007CA48), sum (the gesture engine's signed spin sum, pad
-- +0x1B4), m (right stick strength 0..127, +0x182), stickYaw (world yaw of the right stick, degrees; GMod yaw = PSX
-- atan2(z, x)), anim (movement core state), tick (logic counter), hits (unit directions {cx, cy} (4096) of the bodies
-- of the LAST tick that touched something)}.
-- Returns {start = {names}, stop = {names}, vol = 0..1 for hoop_charged, rumble = value, knock = {vx, vz, vy} in
-- 1/4096 PSX per tick (added to Spike's velocity; anim -> fall), bodies = list (state 1 only), effect = true}.
function M.step(h, inp)
  local out = {start = {}, stop = {}, bodies = {}}
  local anim = inp.anim
  if h.st == 0 then
    if h.snd.charged then h.snd.charged = false; out.stop[#out.stop + 1] = "hoop_charged" end   -- 0x800987AC
    if h.snd.run then h.snd.run = false; out.stop[#out.stop + 1] = "hoop_run" end               -- 0x800987C8
    h.first = false                                                                               -- 0x800987DC
    if inp.allowed then
      local m = inp.m or 0
      if m > 0 and inp.stickYaw then
        local r = math.rad(inp.stickYaw)
        h.ox, h.oz = sra(trunc(4096 * math.cos(r)) * m, M.OFFSET_SHIFT), sra(trunc(4096 * math.sin(r)) * m, M.OFFSET_SHIFT)
      else
        h.ox, h.oz = 0, 0
      end
      local old = h.c
      if old >= M.CHARGE_ON then
        h.st, h.first = 1, true
        if not h.snd.charged then h.snd.charged = true; out.start[#out.start + 1] = "hoop_charged" end
      end
      local c = old + abs(inp.sum or 0) - M.CHARGE_LOSS
      h.c = c < 0 and 0 or c
    else
      h.ox, h.oz = 0, 0                                                                             -- 0x800988AC
    end
    h.hidden = M.HIDE[anim or ""] == true
    return out
  end
  -- state 1: charged
  if anim == "hoop_run" and not h.snd.run then h.snd.run = true; out.start[#out.start + 1] = "hoop_run" end
  out.effect = true                    -- 0x800698B8(9, Spike's position): an effect every tick (kind 9: not ported)
  local hits = inp.hits or {}
  if #hits > 0 then
    local kx, kz = 0, 0
    for _, d in ipairs(hits) do
      kx, kz = kx - d.cx * M.KNOCK, kz - d.cy * M.KNOCK   -- (cos << 5) on 1/4096 units
      h.c = h.c - M.HIT_LOSS
    end
    out.knock = {vx = kx, vz = kz, vy = -M.KNOCK_UP}
  end
  h.hidden = M.HIDE[anim or ""] == true
  if h.hidden then h.c = 0 end                                                                      -- 0x80098B14
  local c = h.c - M.DECAY
  if c < 0 then
    h.st = 0                                                                                        -- 0x80098B44
  else
    if h.snd.charged then out.vol = math.min(M.VOL_BASE + c * M.VOL_STEP, M.VOL_FULL) / M.VOL_FULL end
    out.rumble = math.min(trunc(c * 256 / 320), M.RUMBLE_MAX)
  end
  h.c = c
  out.bodies = M.bodies(inp.tick or 0, c)                                                           -- also on the last tick
  return out
end

-- ------------------------------------------------------------------ poses (set e8_5 rows from idle, GAME DATA)
-- Right stick vs Spike's facing (pad +0x1AC = dot, +0x1AE = cross = fx * sz - fz * sx, EXE 0x80013D64..0x80013DC8),
-- 4096 = 1.0. GMod: d = stick yaw - facing yaw; dot = cos d, cross = sin d (> 0 = the stick on Spike's LEFT).
M.COS30 = 0xDDB
function M.stickVsFacing(stickYaw, facingYaw)
  local d = math.rad((stickYaw or 0) - (facingYaw or 0))
  return trunc(4096 * math.cos(d)), trunc(4096 * math.sin(d))
end

-- conds (EXE 0x800B0298 + 4c): 5 = right stick spinning (state & 0x30, 0x800650D8); 67 / 68 / 59 / 58 need the
-- strength (+0x66) and dot > 0xDDB / dot < -0xDDB / cross > 0xDDB / cross < -0xDDB (0x80064D7C / DAC / D4C / D18).
local function cond(inp, c)
  if c == 5 then return inp.spinning == true end
  if (inp.m or 0) == 0 then return false end
  local dot, cross = inp.dot or 0, inp.cross or 0
  if c == 67 then return dot > M.COS30 elseif c == 68 then return dot < -M.COS30
  elseif c == 59 then return cross > M.COS30 elseif c == 58 then return cross < -M.COS30 end
  return false
end
M.cond = cond

M.SPIN = 140
M.RUN = 141
-- {start anim, cond}: rows 0 -> 128 / 137 / 134 / 131 after cond 5 -> 140 (row order 5, 67, 58, 59, 68)
M.IDLE_ROWS = {{140, 5}, {128, 67}, {137, 58}, {134, 59}, {131, 68}}
M.HOLD_COND = {[129] = 67, [132] = 68, [135] = 59, [138] = 58}
-- range frames (GAME DATA +0x2CBA0, 1 frame per tick)
M.FRAMES = {[128] = 4, [129] = 1, [130] = 4, [131] = 4, [132] = 1, [133] = 4, [134] = 4, [135] = 1, [136] = 4,
            [137] = 4, [138] = 1, [139] = 4, [140] = 14, [141] = 4}
M.SEQ = {[128] = "hoop_fwd_start", [129] = "hoop_fwd", [130] = "hoop_fwd_end",
         [131] = "hoop_back_start", [132] = "hoop_back", [133] = "hoop_back_end",
         [134] = "hoop_left_start", [135] = "hoop_left", [136] = "hoop_left_end",
         [137] = "hoop_right_start", [138] = "hoop_right", [139] = "hoop_right_end",
         [140] = "hoop_spin", [141] = "hoop_run"}

local function enter(h, a) h.pose, h.poseT, h.serial = a, 0, (h.serial or 0) + 1 end

-- One tick of the hoop set's rows for the poses (anims 128-140). coreAnim = the movement core's state ("idle" = main
-- anim 0, "hoop" = a pose is playing). The rows that leave 140 by the left stick / jump (cond 55 / 13 / 14 / 26) are
-- the movement core's (they change its state); here any core state but idle / hoop drops the pose.
-- inp = {spinning, m, dot, cross}. Returns h.pose (nil = none).
function M.poseStep(h, coreAnim, inp)
  if coreAnim ~= "idle" and coreAnim ~= "hoop" then h.pose, h.poseT = nil, 0 return nil end
  local p = h.pose
  if p == nil then
    if coreAnim ~= "idle" then return nil end
    for _, r in ipairs(M.IDLE_ROWS) do
      if cond(inp, r[2]) then enter(h, r[1]) return h.pose end
    end
    return nil
  end
  h.poseT = h.poseT + 1
  local ended = h.poseT >= M.FRAMES[p]
  if p == M.SPIN then
    if not cond(inp, 5) then h.pose, h.poseT = nil, 0                 -- row 140 cond -5 -> 0
    elseif ended then h.poseT = 0 end                                 -- row 140 -> 140
  elseif M.HOLD_COND[p] then
    if cond(inp, 5) then enter(h, M.SPIN)                             -- rows 129 / 132 / 135 / 138 cond 5 -> 140
    elseif not cond(inp, M.HOLD_COND[p]) then enter(h, p + 1)        -- cond -c -> end part
    elseif ended then h.poseT = 0 end                                 -- loop
  elseif M.FRAMES[p - 1] and M.HOLD_COND[p - 1] then                  -- end parts 130 / 133 / 136 / 139
    if ended then h.pose, h.poseT = nil, 0 end                        -- -> 0
  else                                                                -- start parts 128 / 131 / 134 / 137
    if ended then enter(h, p + 1) end
  end
  return h.pose
end

-- ------------------------------------------------------------------ client sounds (weapons/spike_hoop.lua)
-- The client's copy of the start / stop rules of M.step for its own players: on = charged (state 1), run = the core
-- state is hoop_run. 44 starts on the charge and stops in state 0; 45 starts on a charged tick in 141 and stops only
-- in state 0 (EXE 0x80098884 / 0x80098950 / 0x800987AC / 0x800987C8). st = {} per player.
function M.audio(st, on, run)
  local out = {start = {}, stop = {}}
  if on then
    if not st.charged then st.charged = true; out.start[#out.start + 1] = "hoop_charged" end
    if run and not st.run then st.run = true; out.start[#out.start + 1] = "hoop_run" end
  else
    if st.charged then st.charged = false; out.stop[#out.stop + 1] = "hoop_charged" end
    if st.run then st.run = false; out.stop[#out.stop + 1] = "hoop_run" end
  end
  return out
end
-- Loop 44's volume for counter c (EXE 0x80098B5C: 0x200 + 8 c of 0x1000; GUESS: linear in Source's volume).
function M.volume(c) return math.min(M.VOL_BASE + math.max(c or 0, 0) * M.VOL_STEP, M.VOL_FULL) / M.VOL_FULL end

-- ------------------------------------------------------------------ draw helpers (weapons/spike_hoop.lua)
-- Hoop offset in GMod units (world x, y) from the state's PSX offset.
function M.offsetGmod(ox, oz) return ox * 0.25, oz * 0.25 end
-- Ring: yaw (degrees, about bone 0's own up axis; the sign through the PSX -> bone frame mapping is GUESS) and scale.
function M.ringYaw(tick) return -((tick * M.RING_SPIN) % 4096) * 360 / 4096 end
function M.ringScale(c) return 1 + math.max(c or 0, 0) / M.RING_SCALE end

return M
