-- Stadium Attack's swinging spike balls (docs/stadium.md "Spike balls"). Pure (no GMod API): the level data list
-- `spikeballs` (builder/levels/actors.py level_balls), a 30 Hz tick count and points in GMod units.
-- The glue is autorun/spikegmod_levels.lua (server: the clock, hits, sound) and entities/spike_level_ball.lua (the
-- model, its cycle from the same clock on every client).
--
-- data.spikeballs = { {pos = {x, y, z} (the post: record position, y - 215 PSX), dir = 1 | -1, frame0 = 0 | 47,
--                      type = 0x5C | 0x59, model = "models/ae/<map>/spikeball.mdl"}, ... }
local B = {}

B.FRAMES = 100          -- GAME DATA: the animation's range (0, 99); one stored frame per tick
B.HIT_RADIUS = 797      -- EXE 0x8013D9B0: the attack centre, 797 PSX from the post
B.HIT_PHASE = 0x5FA     -- EXE 0x8013D988: angle = 4096 * frame / 100 + 0x5FA (4096 = a turn)
B.ATTACK_R = 120        -- EXE 0x8013D9DC: attack sphere radius (PSX)
B.SPIKE_R = 64          -- EXE (NOTES "Hit shapes"): Spike's body r 64, h 256, centre 128 above his feet
B.SPIKE_H = 256
B.KNOCK = 0x203         -- EXE 0x8013D9F4: knock code -> core/movement.lua KNOCK_TABLE[3] (56 PSX/tick at 568)
B.DAMAGE = 1            -- EXE 0x8013D9EC (Damage(1)); MEASURED HP 5 -> 4 once (conductor, s10)
B.SOUND_TICKS = 23      -- EXE 0x8013D880 / MEASURED: PlaySe 0x81 every 23 ticks ...
B.SOUND_RANGE = 0x400   -- ... when Spike is within 0x400 PSX of the post (0x800570F4(x, z, 0x400); GUESS: a box)
B.SOUND = "stadium_spikeball"  -- builder/soundexport.py (SE 129)
B.MODEL_YAW = -90       -- studiomdl turns every sequence +90 deg yaw (builder test: mdlread.ref_turn); -90 undoes it
-- The model's own animation has the ball at 360 * f / 100 deg (GAME DATA); vanilla draws it where the attack is, at
-- + 0x5FA (MEASURED s10: the blob shadow, drawn at the EXE attack point, sits under the drawn ball, and hits come at
-- the frames the EXE formula gives). So the model is turned by the same 0x5FA (134.47 deg, +x toward +y in GMod).
B.DRAW_YAW = 0x5FA * 360 / 4096
function B.entityYaw() return B.MODEL_YAW + B.DRAW_YAW end
-- Other players (not Spike): no vanilla rule. CHOICE: 20 GMod damage (= Spike's 1 HP in our health) at most every
-- OTHER_REPEAT seconds, and a push away from the ball.
B.OTHER_DAMAGE = 20
B.OTHER_REPEAT = 1
B.OTHER_PUSH = 300

local floor = math.floor

-- frame shown at tick t (0..99): forward objects count up from 0, the 0x59 ones down from 47 (MEASURED relation)
function B.frame(ball, t)
  return (ball.frame0 + (ball.dir or 1) * t) % B.FRAMES
end

-- smooth frame for drawing (fractional tick); same clock as B.frame
function B.frameF(ball, tt)
  return (ball.frame0 + (ball.dir or 1) * tt) % B.FRAMES
end

local function rnd(x) return floor(x + 0.5) end

-- attack centre offset from the post at a frame, GMod units (EXE: t = (f << 12) / 100, a = (t + 0x5FA) & 4095,
-- 797 * rcos(a) >> 12, 797 * rsin(a) >> 12; PSX z -> GMod y)
function B.hitOffset(f)
  local t = floor(f * 4096 / B.FRAMES)
  local a = (t + B.HIT_PHASE) % 4096
  local c = rnd(4096 * math.cos(a * 2 * math.pi / 4096))
  local s = rnd(4096 * math.sin(a * 2 * math.pi / 4096))
  return floor(B.HIT_RADIUS * c / 4096) / 4, floor(B.HIT_RADIUS * s / 4096) / 4
end

-- the attack centre at tick t (GMod {x, y, z}); its height is the post's (EXE: obj +0x28)
function B.hitPos(ball, t)
  local dx, dy = B.hitOffset(B.frame(ball, t))
  return {x = ball.pos.x + dx, y = ball.pos.y + dy, z = ball.pos.z}
end

-- the flat attack test against a body at feet p (EXE 0x80078338: horizontal < r_attack + r_body, vertical gap of the
-- body centre (feet + h / 2) < r_attack + h / 2). r, h: the body, PSX (default Spike's).
function B.touches(hp, p, r, h)
  r, h = r or B.SPIKE_R, h or B.SPIKE_H
  local dx, dy = p.x - hp.x, p.y - hp.y
  local reach = (B.ATTACK_R + r) / 4
  if dx * dx + dy * dy >= reach * reach then return false end
  local cz = p.z + h / 8
  return math.abs(cz - hp.z) < (B.ATTACK_R + h / 2) / 4
end

-- every ball whose attack touches p at tick t -> list of (ball index, hit position)
function B.hitsAt(list, t, p, r, h)
  local out = {}
  for i, ball in ipairs(list or {}) do
    local hp = B.hitPos(ball, t)
    if B.touches(hp, p, r, h) then out[#out + 1] = {i = i, pos = hp} end
  end
  return out
end

-- the swing sound: due at this tick for this ball (every SOUND_TICKS ticks) and someone within range of the post
function B.soundDue(t) return t % B.SOUND_TICKS == 0 end
function B.nearPost(ball, p)
  local r = B.SOUND_RANGE / 4
  return math.abs(p.x - ball.pos.x) < r and math.abs(p.y - ball.pos.y) < r
end

-- non-Spike players: hurt now?
function B.otherDue(last, now) return last == nil or now - last >= B.OTHER_REPEAT end

function B.validate(list)
  if list == nil then return true end
  if type(list) ~= "table" then return false end
  for _, b in ipairs(list) do
    if type(b.pos) ~= "table" or type(b.pos.x) ~= "number" or type(b.frame0) ~= "number"
      or (b.dir ~= 1 and b.dir ~= -1) or type(b.model) ~= "string" then return false end
  end
  return true
end

return B
