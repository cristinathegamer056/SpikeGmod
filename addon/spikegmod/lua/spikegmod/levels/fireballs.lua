-- Stadium Attack's lava fireballs (docs/stadium.md "Lava fireballs"). Pure (no GMod API): the level data list
-- `fireballs` (builder/levels/actors.py level_fireballs), a 30 Hz tick count from one shared clock, a shared seed, and
-- points in GMod units. Glue: autorun/spikegmod_levels.lua (server: clock, seed, hits, sounds) and
-- entities/spike_level_fireball.lua (clients: the same flight from the same clock + seed, the fire trail, the splash).
--
-- data.fireballs = { {pos = {x, y, z} (the record: centre of the launch circle, at the lava floor), type = 0x2F,
--                     model = "models/ae/<map>/fireball.mdl"}, ... }
--
-- Vanilla (EXE overlay 0x8013DAEC; MEASURED exact, 410 samples): a ball starts 100 PSX under its record at r 100,
-- flies straight up and down (vy += 4 per tick, y += vy), and when it is back under the record height (and 30 ticks
-- have passed since the last launch) it is put back at the record height on a random point of the r 300 circle with
-- a new random vy -120..-159 PSX/tick. In vanilla the random numbers come from two global generators (r = r * 5 + 1,
-- high byte; 0x800AE8F0 / 0x800AE8F2) that the whole game steps, so the real sequence is not reproducible: the port
-- uses the same generator per ball, seeded from the shared seed (CHOICE), so every client and the server agree.
local F = {}

F.GRAVITY = 4           -- EXE 0x8013DBB8: vy += 4 per tick (PSX/tick, y down)
F.VY_BASE = -120        -- EXE 0x8013DB7C: vy = -120 - (5 * v >> 5), v = generator high byte (0..255)
F.START_DROP = 100      -- EXE 0x8013DB98: at init y = record y + 100 (under the lava)
F.START_R = 100         -- EXE 0x8013DB44: 0x80056CE0(obj, 100) at init
F.LAUNCH_R = 300        -- EXE 0x8013DD40: 0x80056CE0(obj, 300) at a relaunch
F.REARM = 30            -- EXE 0x8013DD54: +0xC9 = 30, no relaunch test until it is back at 0
F.ATTACK_R = 100        -- EXE 0x8013DC20: attack sphere radius (PSX), at the ball
F.SPIKE_R = 64          -- EXE (NOTES "Hit shapes"): Spike's body r 64, h 256, centre 128 above his feet
F.SPIKE_H = 256
F.KNOCK = 0x202         -- EXE 0x8013DB34: +0x4A = 0x8202; the contact handler 0x80067290 uses & 0x3FFF = 0x202
                        -- -> core/movement.lua KNOCK_TABLE[2] = 40 PSX/tick at 60 deg (MEASURED: ~21 across, 34.6 up)
F.DAMAGE = 1            -- EXE 0x8013DB2C: +0x48 = 0x201: Damage(0x201 & 0xF); MEASURED HP 5 -> 4
-- the damage word's high byte 0x200 (EXE 0x80067494): 0x8006C2E8(2) = the burn effect on Spike (50 ticks), voice
-- 0x8006896C(11) = 139, PlaySe 51; then the knock (0x800677D8): anim 29, PlaySe 95, voice 0x8006896C(9) = 137
F.HIT_SOUNDS = {"spike_hit_2", "spike_voice_hit", "spike_knock", "spike_voice_hurt"}
F.BURN_TICKS = 50       -- EXE 0x8006C2F0: the burn effect's timer (MEASURED 0x32 counting down after the hit)
F.SOUNDS = {"stadium_fireball", "stadium_fireball_2"}   -- EXE 0x8013DD98 / 0x8013DDA4: SE 148 then 67 (soundexport)
F.SOUND_RANGE = 0xA00   -- EXE 0x8013DAC4: 0x800570F4(x, z, 0xA00): dx^2 + dz^2 < 0xA00^2 (PSX)
-- Other players (not Spike): user decision (helper/stadium-fireballs brief) = the spike balls' rule: 20 GMod damage
-- at most every OTHER_REPEAT seconds, and a push away from the ball.
F.OTHER_DAMAGE = 20
F.OTHER_REPEAT = 1
F.OTHER_PUSH = 300
F.MODEL_YAW = -90       -- studiomdl turns every sequence +90 deg yaw (builder test); undone (the rock does not turn)

local floor = math.floor
local function rnd(x) return floor(x + 0.5) end
local function lcg(r) return (r * 5 + 1) % 65536 end            -- EXE 0x8013DB4C..0x8013DB64 (u16)
F.lcg = lcg

-- EXE 0x80056CE0: a = ((v << 12) * 0x80808081 >> 32 + (v << 12)) >> 7, then a mod 4096 (= v * 4096 / 255)
function F.angleOf(v)
  local x = v * 4096
  local hi = floor(x * -2139062143 / 4294967296)                -- mult signed 0x80808081, mfhi
  local a = floor((hi + x) / 128)
  return a % 4096
end
-- EXE 0x8013DB6C..0x8013DB8C: vy = -120 - ((v * 5) >> 5)
function F.vyOf(v) return F.VY_BASE - floor(v * 5 / 32) end

-- EXE 0x80056CE0: x = rx + (R * rsin a) >> 12, z = rz + (R * rcos a) >> 12 (PSX; sra = floor)
function F.circle(a, R)
  local s = rnd(4096 * math.sin(a * 2 * math.pi / 4096))
  local c = rnd(4096 * math.cos(a * 2 * math.pi / 4096))
  return floor(R * s / 4096), floor(R * c / 4096)
end

-- ticks of a launch: the first n >= 1 with y under the record height (EXE 0x8013DCA8: y > +0x9C); after a relaunch
-- the test only runs once +0xC9 (30, -1 per tick) reads 0, i.e. n > 30 (never binding: the shortest flight is 60)
function F.period(vy0, drop)
  local rearm = drop > 0 and 0 or F.REARM
  local n = 1
  while not (drop + n * vy0 + 2 * n * (n + 1) > 0 and n > rearm) do n = n + 1 end
  return n
end

-- One ball's launch list, built on demand from (seed, index). Launch k: T (first tick), P (ticks), dx, dz (PSX offset
-- from the record), vy0, drop (PSX under the record at n = 0: 100 for the first, 0 after).
function F.newSim(list, seed)
  local sim = {list = list or {}, seed = floor(seed or 0) % 65536, balls = {}}
  for i = 1, #sim.list do
    sim.balls[i] = {ra = (sim.seed + 7919 * i) % 65536, rv = (sim.seed * 3 + 104729 * i) % 65536, launches = {}}
  end
  return sim
end

local function addLaunch(b)
  local k = #b.launches
  b.ra = lcg(b.ra); local a = F.angleOf(floor(b.ra / 256))
  b.rv = lcg(b.rv); local vy0 = F.vyOf(floor(b.rv / 256))
  local first = k == 0
  local R, drop = first and F.START_R or F.LAUNCH_R, first and F.START_DROP or 0
  local dx, dz = F.circle(a, R)
  local prev = b.launches[k]
  local L = {T = prev and (prev.T + prev.P) or 0, dx = dx, dz = dz, vy0 = vy0, drop = drop}
  L.P = F.period(vy0, drop)
  b.launches[k + 1] = L
  return L
end

-- the launch (index, record) covering tick t (t >= 0)
function F.launchAt(sim, i, t)
  local b = sim.balls[i]
  if not b then return nil end
  local Ls = b.launches
  if #Ls == 0 then addLaunch(b) end
  while Ls[#Ls].T + Ls[#Ls].P <= t do addLaunch(b) end
  local lo, hi = 1, #Ls                                         -- binary search (t may go back)
  while lo < hi do
    local mid = floor((lo + hi + 1) / 2)
    if Ls[mid].T <= t then lo = mid else hi = mid - 1 end
  end
  return lo, Ls[lo]
end

-- height (PSX, y down) n ticks into a launch, relative to the record: drop + n vy0 + 2 n (n + 1) (MEASURED exact)
function F.dy(L, n) return L.drop + n * L.vy0 + 2 * n * (n + 1) end

local function toG(rec, dx, dz, dy)                             -- PSX offsets -> GMod point (chunks.gm)
  return {x = rec.pos.x + dx / 4, y = rec.pos.y + dz / 4, z = rec.pos.z - dy / 4}
end

-- the drawn ball at tick t (after that tick's update; a relaunch tick shows the new launch point)
function F.pos(sim, i, t)
  local k, L = F.launchAt(sim, i, t)
  return toG(sim.list[i], L.dx, L.dz, F.dy(L, t - L.T)), k, L
end

-- the attack centre at tick t: EXE order = move, attack, then the relaunch test; so on a relaunch tick the attack is
-- still at the old launch's point (under the record height)
function F.attackPos(sim, i, t)
  local k, L = F.launchAt(sim, i, t)
  if t == L.T and k > 1 then
    local P = sim.balls[i].launches[k - 1]
    return toG(sim.list[i], P.dx, P.dz, F.dy(P, P.P))
  end
  return toG(sim.list[i], L.dx, L.dz, F.dy(L, t - L.T))
end

-- smooth draw position for a fractional tick tt (no blend across a relaunch)
function F.drawPos(sim, i, tt)
  if tt < 0 then tt = 0 end
  local t = floor(tt)
  local p0, k0 = F.pos(sim, i, t)
  local p1, k1 = F.pos(sim, i, t + 1)
  if k1 ~= k0 then return p0, k0 end
  local f = tt - t
  return {x = p0.x + (p1.x - p0.x) * f, y = p0.y + (p1.y - p0.y) * f, z = p0.z + (p1.z - p0.z) * f}, k0
end

-- the relaunch ticks in (t0, t1] for ball i -> list of {t, pos (the new launch point, record height)}
function F.relaunches(sim, i, t0, t1)
  local out = {}
  if not sim.balls[i] then return out end
  local k = F.launchAt(sim, i, math.max(t0, 0))
  local Ls = sim.balls[i].launches
  while true do
    F.launchAt(sim, i, Ls[k].T + Ls[k].P)                       -- makes launch k + 1
    k = k + 1
    local L = Ls[k]
    if L.T > t1 then break end
    if L.T > t0 then out[#out + 1] = {t = L.T, pos = toG(sim.list[i], L.dx, L.dz, 0)} end
  end
  return out
end

-- the flat attack test against a body at feet p (EXE 0x80078338, as spikeballs.lua): horizontal < r_attack + r_body,
-- |body centre (feet + h / 2) - attack y| < r_attack + h / 2. r, h: the body, PSX (default Spike's).
function F.touches(hp, p, r, h)
  r, h = r or F.SPIKE_R, h or F.SPIKE_H
  local dx, dy = p.x - hp.x, p.y - hp.y
  local reach = (F.ATTACK_R + r) / 4
  if dx * dx + dy * dy >= reach * reach then return false end
  return math.abs(p.z + h / 8 - hp.z) < (F.ATTACK_R + h / 2) / 4
end

-- every ball whose attack touches p at tick t -> list of {i, pos}
function F.hitsAt(sim, t, p, r, h)
  local out = {}
  for i = 1, #sim.list do
    local hp = F.attackPos(sim, i, t)
    if F.touches(hp, p, r, h) then out[#out + 1] = {i = i, pos = hp} end
  end
  return out
end

-- a relaunch sound is due when someone is within SOUND_RANGE of the launch point (circle on GMod x / y)
function F.inSoundRange(pos, p)
  local r = F.SOUND_RANGE / 4
  local dx, dy = p.x - pos.x, p.y - pos.y
  return dx * dx + dy * dy < r * r
end

function F.otherDue(last, now) return last == nil or now - last >= F.OTHER_REPEAT end

function F.validate(list)
  if list == nil then return true end
  if type(list) ~= "table" then return false end
  for _, b in ipairs(list) do
    if type(b.pos) ~= "table" or type(b.pos.x) ~= "number" or type(b.pos.y) ~= "number" or type(b.pos.z) ~= "number"
      or type(b.model) ~= "string" then return false end
  end
  return true
end

return F
