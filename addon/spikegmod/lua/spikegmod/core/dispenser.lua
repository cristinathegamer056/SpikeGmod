-- Cookie dispenser (vanilla Ape Escape), pure logic: the use, its cooldown and animation, which attacks trigger it,
-- and the flight of the cookies it drops. No GMod calls (tests/lua/test_dispenser.lua runs it on plain Lua).
-- Sources (helper/dispenser 2026-12-10, static EXE + disc; docs/dispenser.md):
-- * EXE 0x800717B4 (record use): record type 2 = the dispenser. Only when its animation is idle (+0x16 = 0) and its
--   cooldown +0xA <= 0: +0x16 = 1, frame 58, cooldown 90 ticks, three cookies 0x80083AA8(1, (x, y - 0x140, z), 3, 0)
--   and PlaySe(15) (2-D).
-- * EXE 0x800719F8 (record tick): frame + 1 a tick; idle loops 0..57; the hit plays 58..87, at 88 back to idle frame
--   0; the cooldown counts down every tick. So the dispenser is used again and again, every 90 ticks at most.
-- * EXE 0x80091060 / 0x80091178 (event object kind 0, table 0x800AF86C): the dispenser's trigger. GAME DATA: all
--   seven dispensers on the disc have flag +8 = 1, so they start (and stay) in state 1: used on a tick when Spike is
--   within the radius +0xE = 512 (GAME DATA, all seven) AND the world hit object was hit this tick (+0x1E >= 0).
-- * EXE 0x80078088 / 0x80078C9C: the world hit object's +0x1E is set only by an attack of kind 6 / 7 / 12 / 13 whose
--   owner's body is kind 1 (Spike) or 5: Spike's club (swing, spin, crawl swing), slingback pellets (all three),
--   Magic Punch, Super Hoop, Sky Flyer rotor. Never the nets (kind 8), an explosive's blast (kind 17), the RC car
--   (owner kind 2) or a monkey's shots (owner kind 3).
-- * EXE 0x80083844 (a2 = 3) + 0x80083CB8 (item tick): the cookie's flight (see M.drop / M.fly).
local M = {}

M.UNIT = 4               -- PSX units per GMod unit (scale 0.25, the whole addon)
M.TICK = 1 / 30          -- vanilla logic tick

-- ---------------------------------------------------------------- the dispenser
M.DROPS = 3              -- EXE 0x800717B4: 0x80083AA8 called three times (kind 1 = cookie)
M.DROP_KIND = "cookie"   -- EXE: kind 1 -> Pickup 0x80078A18 kind 1: Heal(1) (spikegmod/health.lua "cookie")
M.DROP_UP = 0x140        -- EXE 0x800717B4: the cookies start at y - 0x140 (320 PSX = 80 u above the record)
M.COOLDOWN = 0x5A        -- EXE 0x800717B4: +0xA = 90 ticks (3 s) before the next use
M.IDLE_FRAMES = 0x3A     -- EXE 0x800719F8: idle frames 0..57
M.HIT_FIRST = 0x3A       -- EXE 0x800717B4: frame 58 on a use
M.HIT_END = 0x58         -- EXE 0x800719F8: at frame 88 back to state 0, frame 0 (the hit = 30 ticks)
M.SOUND = "dispenser_hit"   -- PlaySe(15), 2-D (builder/soundexport.py)
M.REACH = 512            -- GAME DATA: trigger radius +0xE (all seven dispensers). Spike must be this near (PSX)
-- The world hit object (EXE 0x800910E0: +6 / +8 / +0xA = 80 / 256 / 80). GUESS: an upright box, 80 to each side
-- and 256 tall from the object's position (the model floats 119..260 above it, inside the box).
M.BOX_HALF = 0x50
M.BOX_HEIGHT = 0x100

-- Attack sources (the gadget code's names, core/rccar.lua BLOWN_BY's keys) that trigger it (see the header).
M.HIT_BY = {
  club = true, spin = true, crawl_club = true, pellet = true, punch = true, hoop = true, flyer = true,
  net = false, waternet = false, blast = false, car = false, monkey_shot = false, tantrum = false, peel_trip = false,
  body = false,
}

function M.new() return {state = 0, frame = 0, cool = 0} end

-- One record tick (EXE 0x800719F8).
function M.tick(d)
  d.frame = d.frame + 1
  if d.state == 0 then
    if d.frame >= M.IDLE_FRAMES then d.frame = 0 end
  elseif d.frame >= M.HIT_END then
    d.state, d.frame = 0, 0
  end
  if d.cool > 0 then d.cool = d.cool - 1 end
end

function M.ready(d) return d.state == 0 and d.cool <= 0 end

-- [helper/disp100] The server's next Think: idle and ready = nothing changes that matters (the idle bob is drawn by
-- the client from the clock, frame_at), so it sleeps IDLE_THINK s; a use wakes it (ENT:GadgetHit). Else every tick.
M.IDLE_THINK = 1          -- CHOICE: s between Thinks of an idle dispenser (100 of them: 100 Thinks a second)
function M.think_delay(d) return M.ready(d) and M.IDLE_THINK or 0 end

-- A use (EXE 0x800717B4). Returns true when it dispensed (the caller drops M.DROPS cookies and plays M.SOUND).
function M.use(d)
  if not M.ready(d) then return false end
  d.state, d.frame, d.cool = 1, M.HIT_FIRST, M.COOLDOWN
  return true
end

-- Does an attack trigger it? source = a M.HIT_BY key; dist = the attacking player's distance to the dispenser's
-- position (GMod units; nil = no player, e.g. a monkey's attack).
function M.triggers(source, dist)
  if not M.HIT_BY[source] or not dist then return false end
  return dist < M.REACH / M.UNIT
end

-- Frame to draw from the time since the last use (seconds; nil = never used) and a free-running idle clock.
function M.frame_at(since, idle)
  if since and since >= 0 then
    local t = math.floor(since / M.TICK + 1e-6)
    if t < M.HIT_END - M.HIT_FIRST then return M.HIT_FIRST + t end
    idle = since - (M.HIT_END - M.HIT_FIRST) * M.TICK
  end
  return math.floor((idle or 0) / M.TICK + 1e-6) % M.IDLE_FRAMES
end

-- The hit box in GMod units around the dispenser's position p ({x, y, z}, z up): {x0, y0, z0, x1, y1, z1}.
function M.box(p)
  local h, t = M.BOX_HALF / M.UNIT, M.BOX_HEIGHT / M.UNIT
  return {p.x - h, p.y - h, p.z, p.x + h, p.y + h, p.z + t}
end

-- Sphere att = {x, y, z, r} (GMod) against the box at p: closest point of the box nearer than r.
function M.touches(att, p)
  local b = M.box(p)
  local function gap(v, lo, hi) if v < lo then return lo - v elseif v > hi then return v - hi end return 0 end
  local dx, dy, dz = gap(att.x, b[1], b[4]), gap(att.y, b[2], b[5]), gap(att.z, b[3], b[6])
  return dx * dx + dy * dy + dz * dz < att.r * att.r
end

-- A club hit volume (core/gadget_rules.lua M.VOL entry s = {fwd, up, r, ring?}) placed for a swing sw = {x, y,
-- feetZ, fx, fy}: does it touch the dispenser at p? Same placement as core/rccar.lua volume_touches.
function M.volume_touches(sw, s, p)
  local cx, cy
  if s.ring then
    local dx, dy = p.x - sw.x, p.y - sw.y
    local l = math.sqrt(dx * dx + dy * dy)
    if l < 1e-6 then dx, dy, l = 1, 0, 1 end
    cx, cy = sw.x + dx / l * s.fwd, sw.y + dy / l * s.fwd
  else
    local fl = math.sqrt(sw.fx * sw.fx + sw.fy * sw.fy)
    if fl < 1e-6 then return false end
    cx, cy = sw.x + sw.fx / fl * s.fwd, sw.y + sw.fy / fl * s.fwd
  end
  return M.touches({x = cx, y = cy, z = sw.feetZ + s.up, r = s.r}, p)
end

-- ---------------------------------------------------------------- the dropped cookies (PSX units, y DOWN)
-- Two 16-bit LCGs, x = x * 5 + 1 (EXE 0x800AE8F0 and 0x800AE8F2); a draw = (x >> 8) & 0x1F.
function M.lcg(x) return (x * 5 + 1) % 65536 end
local function draw(r, k)
  r[k] = M.lcg(r[k])
  return math.floor(r[k] / 256) % 32
end

M.SPREAD = 16            -- EXE 0x80083A30 / 0x80083A50: vx, vz = draw - 16 (-16 .. 15 a tick)
M.LIFT = 0xFFE1          -- EXE 0x80083A58: vy = 0xFFE1 - draw = -31 .. -62 (up)
M.GRAVITY = 7            -- EXE 0x800840C0: vy + 7 a tick, after the move
M.REST_UP = 0x40         -- EXE 0x800840CC: rests 64 above the ground probe 0x80043400
M.WALL_DEPTH = 0x80      -- EXE 0x800840EC: more than 128 under the rest height = a wall: x / z undone, halved, back
M.SETTLE = -14           -- EXE 0x80084194: after a bounce vy = -vy / 3; vy >= -14 -> it stays
M.AIR_MAX = 0x5A         -- EXE 0x800841C0: after 90 ticks it stays where it is
M.LIFE = 0xF0            -- EXE 0x800841A0: then 240 ticks before it is gone (0x800841D8)
M.BLINK = 45             -- EXE 0x800843D4: in the last 45 ticks drawn only when the timer is odd
M.BOUNCE_FX = 4          -- EXE 0x800841B0: effect list 4 at each landing (not decoded: GUESS look in the entity)

-- A dropped cookie at pos {x, y, z} (PSX, y down). r = {a, b} the two LCG states (changed). EXE 0x80083844, a2 = 3.
function M.drop(pos, r)
  local spin = draw(r, "a")                  -- 0x800838AC: +0x16
  local vx = draw(r, "a") - M.SPREAD          -- 0x80083A0C
  local vz = draw(r, "b") - M.SPREAD          -- 0x80083A18 (the second LCG)
  local vy = M.LIFT - draw(r, "a") - 65536    -- 0x80083A60: s16
  return {x = pos.x, y = pos.y, z = pos.z, vx = vx, vy = vy, vz = vz, state = 0, age = 0, timer = 0, spin = spin}
end

local function trunc(a, b) local q = a / b return q >= 0 and math.floor(q) or -math.floor(-q) end

-- One item tick (EXE 0x80083CB8, kind 1, a2 = 3). ground(c) -> the ground's y under c (PSX, y down) or nil.
-- Returns "bounce" on a landing (effect 4), "gone" when its time is up, else nil.
function M.fly(c, ground)
  local ev
  if c.state == 0 then
    c.x, c.y, c.z = c.x + c.vx, c.y + c.vy, c.z + c.vz
    c.vy = c.vy + M.GRAVITY
    local g = ground(c)
    local rest = g and (g - M.REST_UP) or nil
    if rest and c.y >= rest then
      if c.y - rest > M.WALL_DEPTH and (c.vx ~= 0 or c.vz ~= 0) then   -- into a wall
        c.x, c.z = c.x - c.vx, c.z - c.vz
        c.vx, c.vz = trunc(-c.vx, 2), trunc(-c.vz, 2)
      else
        c.y = rest
        c.vy = trunc(-c.vy, 3)
        if c.vy >= M.SETTLE then c.state, c.timer = 1, M.LIFE end
      end
      ev = "bounce"
    end
    if c.state == 0 and c.age >= M.AIR_MAX then c.state, c.timer = 1, M.LIFE end
  elseif c.timer > 0 then
    c.timer = c.timer - 1
    if c.timer == 0 then ev = "gone" end
  end
  c.age = c.age + 1
  return ev
end

-- Drawn this tick? (timer = the item's +0x17: 0 while flying)
function M.visible(timer)
  if timer < 1 or timer > M.BLINK then return true end
  return timer % 2 == 1
end

return M
