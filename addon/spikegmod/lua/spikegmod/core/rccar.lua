-- RC Car (gadget index 7), pure Lua (no GMod API). Glue: spikegmod/input_sv.lua (put down / recall, the owner's
-- stick), entities/spike_rccar_car.lua (the car: world traces, sounds, effects, hits), weapons/spike_rccar.lua (the
-- remote), spikegmod/camera.lua (the camera turning toward the car). Docs: docs/rccar.md.
-- Every value is the EXE's (SCUS-94423, static disassembly build/archive/controlsstudy-scratch/all.asm) unless tagged
-- GUESS or CHOICE. Units: PSX world units (4 per GMod unit), velocities in PSX units per 30 Hz tick, PSX y points DOWN
-- (GMod z = -y / 4); PSX x = GMod x, PSX z = GMod y (core/camera.lua toPsx). Angles: GMod degrees unless marked.
--
-- Car object 0x800F5A20: +0x24 pos (s32 x3), +0x30 velocity (s32 x3), +0x44 / +0x46 radius / height 0x40, +0x50 hit
-- word, +0x60 facing (s16 x3, 4096), +0x68 ground tilt, +0x70 active, +0x74 / +0x76 surface attribute old / new,
-- +0x78 launch counter, +0x7A water counter. Spawn 0x80099360, per tick 0x800994A8 (update) and 0x80099AE0 (draw,
-- also parks the car), removal 0x8009946C. World collision record type 2 (0x80071E44): the motor loop 0x80072A14 and
-- the wall / ground code of the collision pass 0x80072738.
local M = {}
local floor, abs, sqrt = math.floor, math.abs, math.sqrt

M.TICK = 1 / 30
M.UNIT = 4                     -- PSX units per GMod unit (builder/apeexport.py scale 0.25)

-- ------------------------------------------------------------------ numbers
M.LAUNCH_TICKS = 10            -- EXE 0x80099448: +0x78 = 10 at the spawn
M.LAUNCH_SHIFT = 8             -- EXE 0x80099514..0x80099538: v = Spike's facing (s16, 4096) >> 8 = 16 a tick ahead
M.GRAVITY = 7                  -- EXE 0x800994F8: vy += 7 every tick (y down)
M.VY_MIN = -14                 -- EXE 0x800994E0: vy is raised to -14 before the gravity (rises at most 7 a tick)
M.TURN = 0x155                 -- EXE 0x8009968C: Turn(stick world vector +0x19C, car facing +0x60, 0x155)
M.TURN_DEG = M.TURN * 360 / 4096   -- 29.97 deg a tick
M.SPEED_DIV = 12288            -- EXE 0x800996A8..0x800996F4: target = facing * m / 6 >> 11 (signed, truncated)
M.ACCEL = 4                    -- EXE 0x80099A20: v = Approach(v, target, 4) per axis (0x800463A4)
M.STEEP = 0x200                -- EXE 0x80099714: |ground gradient| > 0x200 (steeper than 45 deg along that axis) ...
M.SLIDE = 0xE00                -- EXE 0x80099724: ... target = v + 0xE00 / gradient on that axis (slides downhill)
M.HIT_SPEED2 = 0x385           -- EXE 0x800997E8: vx^2 + vz^2 >= 901 (speed >= 30.02) -> an attack body this tick
M.HIT_RADIUS = 0x50            -- EXE 0x80099840: body radius 80 (list 6, code 0x201)
M.HIT_ATTACK = 0x22            -- EXE 0x80099848: attack 0x22 (& 0xF0 = 0x20: the monkey's stun, EXE 0x80041280)
M.RADIUS = 0x40                -- EXE 0x80099438: +0x44 = 64 (world cylinder radius, 0x80073450)
M.HEIGHT = 0x40                -- EXE 0x8009943C: +0x46 = 64 (the body sits h / 2 above the car, ground probe h / 2)
M.WATER_TICKS = 0x1F           -- EXE 0x8009991C: 31 ticks in water -> gone (effect 0x102, sound 121)
M.RIPPLE_EVERY = 8             -- EXE 0x80099950: tick & 7 == 0 -> ripple 0x80070B70
M.MOTOR_MIN = 3                -- EXE 0x80072A60: |vx| + |vz| < 3 -> motor off
M.PITCH_REST = 0xD00           -- EXE 0x80072AB8 (and RAM 0x800B2134 in all three captures)
M.PITCH_MAX = 0x1FFF           -- EXE 0x80072B74
M.CAM_FAR = 0x180              -- EXE 0x8004AB64: the car more than 384 from Spike (x/z) ...
M.CAM_K = 0x2900               -- EXE 0x8004AB28: ... a = 0x2900 / depth + 16 -> * 40 / 32, 16..40
M.CAM_STICK = 0x15             -- EXE 0x8004ABE8: stick strength >= 21 -> the camera aims at the car again (+0x81)

-- Sounds (common bank ids; builder/soundexport.py names)
M.SND_MOTOR = "rccar_motor"    -- 22, loop (0x80071F28 at the spawn, 0x80072AEC), pitch +0x2134
M.SND_REV = "rccar_rev"        -- 22's first key (a one-shot rev with a pitch slide), at each start (builder SPLIT)
M.MOTOR_DELAY = 48 / 480       -- GAME DATA (sound 22's script): the looped key starts at script time 48 (480 a second)
M.SND_STOP = "rccar_stop"      -- 23, 3-D at the car when the motor stops (0x80072AAC)
M.SND_PUT = "rccar_put"        -- 46, put down (0x8007AE34, 2-D)
M.SND_SPLASH = "rccar_splash"  -- 114, into water (0x800998F8, 2-D)
M.SND_POOF = "rccar_poof"      -- 121, gone (water, hit, wall) (0x80099990 / 0x80099934 / 0x80072FF4, 2-D)

local function trunc(a, b) local q = a / b if q < 0 then return -floor(-q) end return floor(q) end
M.trunc = trunc
local function norm(d) d = d % 360 if d > 180 then d = d - 360 end return d end
M.norm = norm

-- Facing vector (4096) of a yaw: x = PSX x = GMod x, z = PSX z = GMod y. GUESS rounding (rcos / rsin tables).
function M.vec(yaw)
  local a = math.rad(yaw)
  return floor(math.cos(a) * 4096 + 0.5), floor(math.sin(a) * 4096 + 0.5)
end

-- Turn 0x80066C90: rotate by the rate when the angle is larger, else take the target (as core/radar.lua M.turn).
function M.turn(cur, target)
  local diff = norm(target - cur)
  if abs(diff) <= M.TURN_DEG then return norm(target) end
  return norm(cur + (diff > 0 and M.TURN_DEG or -M.TURN_DEG))
end

-- Approach 0x800463A4: a toward b by at most step.
function M.approach(a, b, step)
  local d = a - b
  if d == 0 then return a end
  if d >= step then return a - step end
  if d > -step then return b end
  return a + step
end

-- Ground gradient (scratch 0x1F8003FC / 0x1F8003FE of the ground probe 0x80043400) from a GMod surface normal: the
-- car's tilt is normalize(-gx, 0x200, -gz) (EXE 0x80099574..0x80099590, y down), so g = 0x200 * horizontal / up.
function M.gradient(n)
  if not n or not n.z or n.z <= 0 then return 0, 0 end
  return trunc(M.STEEP * n.x, n.z), trunc(M.STEEP * n.y, n.z)
end

-- A new car at Spike's feet (EXE 0x80099360): velocity 0, facing = Spike's, launch 10, motor loop started (the type-2
-- collision record, 0x80071F28). pitch: the motor's pitch word survives between cars (RAM 0x800B2134); nil = 0xD00.
function M.new(pos, yaw, pitch)
  return {pos = {x = pos.x, y = pos.y, z = pos.z}, vx = 0, vy = 0, vz = 0, yaw = norm(yaw or 0), launch = M.LAUNCH_TICKS,
          water = 0, wasWater = false, active = true, motor = true, pitch = pitch or M.PITCH_REST, old = 0, body = nil}
end

-- One update tick (EXE 0x800994A8, then the draw fn's parking 0x80099BFC). inp = {
--   held      Spike holds the RC car (0x800EC2D2 == 7),
--   allowed   0x8007CA48(7) and HP > 0 (+0xE8),
--   m         right stick strength 0..127 (pad +0x182), stickYaw = its world yaw (pad +0x19C),
--   spikeYaw  Spike's facing (read live during the launch),
--   grounded  car y >= ground y under it (0x80043400), normal = the ground's GMod normal (tilt, steep rule),
--   water     the surface attribute at the car is water (0x800797F8 >> 12 == 1),
--   hit       an enemy attack touched the car this tick (+0x50 >> 28 == 0xB),
--   tick      the global logic counter (dust / ripple parity) }.
-- Returns a list of events: "dust", "splash", "ripple", "poof", "blast". s.body = {up, r, attack} or nil.
function M.step(s, inp)
  local ev = {}
  s.body = nil
  if not s.active then return ev end
  local tick = inp.tick or 0
  -- 0x800994D8: gravity
  if s.vy < M.VY_MIN then s.vy = M.VY_MIN end
  s.vy = s.vy + M.GRAVITY
  if s.launch > 0 then
    -- 0x80099500: launched along Spike's facing, nothing else this tick
    s.launch = s.launch - 1
    local fx, fz = M.vec(inp.spikeYaw or s.yaw)
    s.vx, s.vz = floor(fx / 2 ^ M.LAUNCH_SHIFT), floor(fz / 2 ^ M.LAUNCH_SHIFT)
    if not inp.held then s.vx, s.vz, s.vy = 0, 0, s.vy + M.GRAVITY end   -- the draw fn's parking (0x80099C0C)
    return ev
  end
  -- 0x800995F4: the target velocity
  local tx, tz = 0, 0
  local driven = inp.held == true and inp.allowed == true
  if driven then
    if not inp.grounded then
      tx, tz = s.vx, s.vz                              -- 0x800997B4: in the air it keeps its velocity
    else
      local m = inp.m or 0
      if m ~= 0 and inp.stickYaw then s.yaw = M.turn(s.yaw, inp.stickYaw) end
      local fx, fz = M.vec(s.yaw)
      tx, tz = trunc(fx * m, M.SPEED_DIV), trunc(fz * m, M.SPEED_DIV)
      local gx, gz = M.gradient(inp.normal)
      if gx + M.STEEP < 0 or gx + M.STEEP > 2 * M.STEEP then tx = s.vx + trunc(M.SLIDE, gx) end   -- sltiu 0x401
      if gz + M.STEEP < 0 or gz + M.STEEP > 2 * M.STEEP then tz = s.vz + trunc(M.SLIDE, gz) end
    end
    -- 0x800997C0: an attack body while fast (the speed before this tick's approach)
    if s.vx * s.vx + s.vz * s.vz >= M.HIT_SPEED2 then
      s.body = {up = M.HEIGHT / 2, r = M.HIT_RADIUS, attack = M.HIT_ATTACK}
    end
  end
  -- 0x80099898: water
  if inp.water then
    if not s.wasWater then ev[#ev + 1] = "splash"; s.water = 0 end
    s.water = s.water + 1
    if s.water >= M.WATER_TICKS then
      ev[#ev + 1] = "poof"; s.active = false
    elseif tick % M.RIPPLE_EVERY == 0 then
      ev[#ev + 1] = "ripple"
    end
  end
  s.wasWater = inp.water == true
  -- 0x80099978: hit by an enemy attack -> a kind-6 blast (0x80085630, the explosive's blast) and gone
  if inp.hit and s.active then
    ev[#ev + 1] = "blast"; ev[#ev + 1] = "poof"; s.active = false
  end
  -- 0x800999E4: the velocity (the vy < -7 branch cannot run: vy >= -7 after the gravity above)
  local nx, nz = M.approach(s.vx, tx, M.ACCEL), M.approach(s.vz, tz, M.ACCEL)
  s.vx, s.vz = nx, nz
  if (nx ~= tx or nz ~= tz) and tick % 2 == 0 then ev[#ev + 1] = "dust" end   -- 0x80099A58: effect 4
  -- 0x80099BFC (draw fn): not held -> parked: no horizontal speed, gravity twice
  if not inp.held then s.vx, s.vz, s.vy = 0, 0, s.vy + M.GRAVITY end
  return ev
end

-- Landing (EXE 0x80072DCC): the ground probe found ground above the new position: vy = ground - y (PSX), y = ground.
-- dy: how far the car moved up to the ground this tick, in PSX units (positive = up).
function M.land(s, dyUp) s.vy = -floor(dyUp + 0.5) end

-- The motor loop (EXE 0x80072A14, collision pass, after the update). Returns "start", "stop" or nil; s.pitch is the
-- loop's pitch word (4096 = the sample's own pitch): 0xD00 + the speed^2 gained since it started, 0..0x1FFF.
function M.motor(s)
  local a = abs(s.vx) + abs(s.vz)
  if a < M.MOTOR_MIN then
    if s.motor then s.motor, s.pitch, s.old = false, M.PITCH_REST, 0; return "stop" end
    return nil
  end
  local out
  if not s.motor then s.motor = true; out = "start" end
  local s2 = s.vx * s.vx + s.vz * s.vz
  local p = s.pitch + (s2 - s.old)
  if p > M.PITCH_MAX then p = M.PITCH_MAX elseif p < 0 then p = 0 end
  s.pitch, s.old = p, s2
  return out
end

-- GMod pitch percent of a pitch word (ChangePitch 100 = the sample's own rate).
function M.pitchPercent(p) return 100 * p / 4096 end

-- GMod displacement of this tick's velocity (x, y, z).
function M.delta(s) return s.vx / M.UNIT, s.vz / M.UNIT, -s.vy / M.UNIT end

-- ------------------------------------------------------------------ put down / recall (EXE 0x8007ADF4, 0x80099360)
-- The held gadget's button pressed again (or R3, 0x8006328C) with the RC car held: refused in posture class 0xC
-- (+0x70 & 0xF0 == 0xC0: GUESS swimming) or when 0x8007CA48(7) refuses; a car still in its 10-tick launch: nothing;
-- a car already out: removed (no sound, no effect) and a new one put down at Spike's feet. Sound 46.
-- Returns "put", "replace" or nil.
function M.put(car, allowed, swimming)
  if not allowed or swimming then return nil end
  if car and car.active then
    if car.launch > 0 then return nil end
    return "replace"
  end
  return "put"
end

-- ------------------------------------------------------------------ the camera (EXE 0x8004A978 / 0x8004AA58)
-- Used instead of the plain follow camera while Spike holds the RC car, the car is out and the game is in normal play
-- (not in levels 0x35, 0x36, 0x3A, 0x50, 0x52, 0x54, 0x61: none in GMod). It is the follow camera on Spike with:
--   rig +0x80 = a: when the car is more than 384 from Spike (x / z) and the right stick is out, the yaw offset decays
--     by (64 - a) / (65 - a) a tick (in place of the 18-still-ticks recenter, 0x80049878), a from the car's depth;
--   rig +0x81: set at the put-down (0x8004AA24), at the rig's init (0x8004943C) and by a stick >= 21; cleared by L1
--     (0x8004871C). While set, "behind Spike" is computed from normalize(car - Spike) instead of Spike's facing
--     (scratch 0x1F800040, read by 0x80048DD0): the camera swings round Spike to look toward the car.
-- distXZ: |car - Spike| on x / z (PSX); depth: the car's lead point (car + 4 v, x / z) in front of the camera, in
-- GMod units (RotTransPers returns view z / 4 = GMod units); m: stick strength. Returns a (0 = none) and whether the
-- flag is set this tick.
function M.camRate(distXZ, depth, m)
  local a = 0
  if distXZ > M.CAM_FAR and (m or 0) ~= 0 then
    local d = floor(depth or 1)
    if d < 1 then d = 1 end
    local v = trunc(M.CAM_K, d) + 16
    local a0 = v <= 0 and 1 or (v < 41 and v or 40)
    a = floor(a0 * 40 / 32)
    if a < 16 then a = 16 elseif a > 40 then a = 40 end
  end
  return a, (m or 0) >= M.CAM_STICK
end

-- ------------------------------------------------------------------ what blows the car up (helper/rcblast)
-- The car's body is a type-2 record of the body pool (0x80071E44(2, car + 0x24, car), EXE 0x800993C0): its +0x2C hit
-- word is car +0x50. The collision pass (0x800725C0, jump table 0x800A5D40 by record kind) tests attack records
-- against bodies: kinds 6 / 7 / 12 / 13 (and 8 / 14 / 15) through 0x80078088, which takes bodies of kinds 1-5, so
-- the car; kind 16 through 0x80077D18 (bodies of kind 1 = Spike only); kind 17 through 0x80077EE8 (kinds 3-5 only).
-- An attack of kind 6 / 7 / 12 / 13 touching the car writes 0xB0000000 | attack << 12 | code into car +0x50
-- (0x800784A4..0x800784C4), and the car's next update blasts it (0x80099978). Filters in 0x80078088 that apply to
-- the car: the attack's owner is the car itself (never), the car's word is already set this pass (one hit). No owner
-- or team test: Spike's own attacks hit his car. Kind 8 (net) writes only into kind-3 bodies (monkeys), 14 / 15 write
-- class 0xE / 0xF (not 0xB). By source (record kind, registration, owner):
--   club swing club:5 f4 / f5 spheres (kind 6, 0x800646B4, Spike): yes, but 296 / 280 PSX up: out of reach of a car
--     on Spike's ground (vertical gap 248+ > 144 + 32); the frame-6 blade bodies (kind 6, 0x8007C468, Spike) and the
--     crawl swing (kind 6, 128 up): yes
--   club spin (type-6 blade bodies, kind 6, 0x8007C468, Spike): yes
--   Monkey Net, Water Net (kind 8, 0x80064798 / 0x80064838 / 0x8007C948): no
--   slingback pellets, all three ammo types (kind 7, 0x8008511C): yes. The explosive's blast (kind 17, 0x80085D04,
--     radius 48 t, attack 0xE36): no, it only reaches kinds 3-5; so the car's own blast never chains into Spike / car
--   Super Hoop ring bodies (kind 6, 0x80098C54 / CFC / DA4, Spike): yes (and Spike bounces off as off a monkey: the
--     body's +0x2C is set, 0x60000000)
--   Magic Punch glove bodies (kinds 13 / 12, 0x8007A954 / 0x8007A9FC, Spike): yes
--   Sky Flyer: the rotor body (kind 6, 0x80063270, Spike) while the flyer is held (+0xF2 == 6), Spike is in anim
--     0x84 (fly) and rising (+0x34 < -7): 256 PSX above his feet, r 128, attack 0x12, code 0x201: yes (a car above)
--   the car's own fast body (kind 6, 0x80099878, owner the car): never itself
--   monkey shots: bullets, blaster, missile, rock, bomb, tantrum kinds 3 / 4 and the peel's trip body (kind 6,
--     0x80059AE4 / 0x800581E8, owner the shot / monkey): yes
--   Spike's body (kind 1), monkeys' bodies (kind 3): bodies never test bodies: walking or a monkey bumping into the car
--     does nothing
--   level sensors (kind 9, 0x800788B8): they read the car (switches), they do not hit it
-- In GMod (CHOICE): other players' gadgets follow the same rule (no pvp test: vanilla has no team test either),
-- GMod damage (bullets, explosions, NPCs) from anyone but the owner blasts it (helper/rccar's rule, kept).
M.BLOWN_BY = {
  club = true, spin = true, crawl_club = true, net = false, waternet = false,
  pellet = true, blast = false, hoop = true, punch = true, flyer = true, car = true,
  monkey_shot = true, tantrum = true, peel_trip = true, body = false,
}

-- The car body seen by an attack (0x80078338..0x80078408, centre 0x80077C28 = position - h / 2): flat test, horizontal
-- distance < r_attack + 64 and vertical gap from the body centre (32 PSX up) < r_attack + 32. GMod units.
M.BODY_R = M.RADIUS / M.UNIT            -- 16 u
M.BODY_HALF = M.HEIGHT / 2 / M.UNIT     -- 8 u

-- att = {x, y, z, r}: the attack body's centre and radius (GMod); feet = the car's position (its bottom).
function M.touches(att, feet)
  local dx, dy = att.x - feet.x, att.y - feet.y
  return sqrt(dx * dx + dy * dy) < att.r + M.BODY_R and abs(att.z - (feet.z + M.BODY_HALF)) < att.r + M.BODY_HALF
end

-- A gadget hit volume of core/gadget_rules.lua (s = {fwd, up, r, ring?}) placed for a swing sw = {x, y, feetZ, fx, fy}
-- (GadgetRules.in_reach's): does it touch the car at feet? A ring (the spin, swept round Spike) is tested at the point
-- of its circle nearest the car.
function M.volume_touches(sw, s, feet)
  local cx, cy
  if s.ring then
    local dx, dy = feet.x - sw.x, feet.y - sw.y
    local l = sqrt(dx * dx + dy * dy)
    if l < 1e-6 then dx, dy, l = 1, 0, 1 end
    cx, cy = sw.x + dx / l * s.fwd, sw.y + dy / l * s.fwd
  else
    local fl = sqrt(sw.fx * sw.fx + sw.fy * sw.fy)
    if fl < 1e-6 then return false end
    cx, cy = sw.x + sw.fx / fl * s.fwd, sw.y + sw.fy / fl * s.fwd
  end
  return M.touches({x = cx, y = cy, z = sw.feetZ + s.up, r = s.r}, feet)
end

-- Sky Flyer rotor body (EXE 0x800631F0..0x80063284): flyer held, anim "fly" (0x84), vy (movement core units, 4096 =
-- 1 PSX a tick, y down) truncated < -7; centre 256 PSX above the feet (+0x28 - 0x100), r 128, attack 0x12 (monkey
-- flinch), code 0x201. Returns the body (GMod units: up, r, attack) or nil. GUESS: the EXE reads +0x34 before this
-- tick's move (0x800632EC sets it later in the same fn): the last tick's speed, as here.
M.FLYER_BODY = {up = 0x100 / M.UNIT, r = 0x80 / M.UNIT, attack = 0x12}
function M.flyer_body(anim, vy)
  if anim ~= "fly" or not vy then return nil end
  if trunc(vy, 4096) >= -7 then return nil end
  return M.FLYER_BODY
end

-- SquareRoot0 stand-in (0x800303C0): floor(sqrt) (GUESS: the libgte table may differ by a unit).
function M.isqrt(n) return floor(sqrt(n)) end

-- The "behind" direction while +0x81 is set: VectorNormalS(car - Spike) (3-D, 4096), PSX vectors.
function M.camFace(car, spike)
  local dx, dy, dz = car.x - spike.x, car.y - spike.y, car.z - spike.z
  local l = sqrt(dx * dx + dy * dy + dz * dz)
  if l < 1e-6 then return nil end
  return {x = trunc(dx * 4096, l), y = trunc(dy * 4096, l), z = trunc(dz * 4096, l)}
end

-- ------------------------------------------------------------------ monkeys (EXE 0x80042564)
-- While Spike holds the RC car, each monkey takes whichever is nearer (3-D, 0x80034684) as its "Spike": the car
-- (posture nibble 1 = idle, 0x80040614) if strictly nearer. CHOICE: only while a car is out (vanilla keeps using the
-- last car position after it is gone).
function M.carIsNearer(mon, spike, car)
  local function d2(a, b) return (a.x - b.x) ^ 2 + (a.y - b.y) ^ 2 + (a.z - b.z) ^ 2 end
  return car ~= nil and d2(mon, car) < d2(mon, spike)
end

return M
