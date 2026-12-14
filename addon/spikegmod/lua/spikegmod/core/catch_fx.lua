-- [helper/catchfx] The Time Net capture effect, vanilla (pure Lua: no GMod calls; tests/lua/test_catch_fx.lua).
-- Static disassembly of research/captures/gadget_net_ram.bin (SCUS-94423 in RAM) + disc entry 1 (the effect texture
-- page). Evidence and the full decode: research/NOTES.md "Capture effect". Tags: EXE / GAME DATA / GUESS / CHOICE.
--
-- What vanilla does when the net catches a monkey (EXE):
-- * Game event 8 (0x8005D7C8 -> 0x8007B374 case 8, 0x8007B5E0): game mode 8 (the capture), countdown C = 38 ticks
--   (0x800F5174). Mode 8 runs only 0x8007C2A0 each tick: Spike drawn in his pose (frozen), the caught monkey drawn as a
--   copy (object 0x800F50B0) held in the net (midpoint of two net points), playing logical anim 0 (idle) in a loop.
-- * C = 38: Spike's voice 132 (0x8006896C(5)), capture camera (0x8004BC9C: sound 82, camera rig of type 4 mode 2|3 =
--   a cut to a capture view), and the effect 0x8006C6A4(monkey pos): centre = monkey pos - 64 y (64 PSX up), its own
--   countdown E = 30 (0x800BAD80), ticked by 0x8006C6D4:
--     E = 30: 3 tilted rings 0x800B1A8C (delay 0, 1, 2; normal = random vector), flat ring 0x800B1AE0, scripts 0x112 +
--             0x108 (particles), sphere 0x8006ED78(r 600 -> 0, 15 ticks); sounds 54 + 55.
--     E = 18: sound 56.   E = 14: sound 57.
--     E =  5: flat ring 0x800B1A38 x 2 (delays 9 and 3).
--     E =  1: 20 x particle 0x29, scripts 0x112, 0x109, 0x108, column rings 0x800B193C (delay 2) + 0x800B1990;
--             sounds 58, 59, 60.
-- * C < 9 (the last 8 ticks): the monkey copy is scaled (c/9, 2 - c/9, c/9) (x, y = up, z) and turned 2c/9 of a turn
--   (0x8007C02C: 0x800305B0 + 0x80030890); at C = 0 the mode ends (0x8007B374(0)) and the monkey is gone.
-- Spike's pose and the capture camera are not ported (CHOICE, GMod is multiplayer; see NOTES). Everything here is in
-- PSX units around the effect centre (x, y DOWN, z); the client converts (x, z, -y) x 0.25.
local M = {}

M.TICKS = 38                 -- EXE 0x8007B5FC: the capture lasts 38 ticks; the monkey copy is drawn for C = 38..1
M.FX_START = 30              -- EXE 0x8006C6C4: effect countdown 30 (sounds 54+55 .. 58-60 = sound_logic CAPTURE)
M.CENTRE_UP = 64             -- EXE 0x8006C6B8: centre y = monkey y - 0x40 (64 PSX = 16 GMod units up)
M.SHRINK = 9                 -- EXE 0x8007C028: C < 9 -> squash / stretch / spin
M.SPRITE_H = 259.8 / (328 * 0.742) -- EXE 0x80069A74: sprite height h x 0x5B05B33*11685/2^32 / z px vs the lens'
                                   -- 328 x 0.742 per unit: a sprite is 1.0675 x as tall as it is wide
-- [helper/victorysparkle] EXE 0x80069A1C..0x80069A70: the divisor is SZ3 >> 2 (mfc2 SZ3; sra 2; also the OT index), so
-- the width on screen is 328 w / (SZ / 4) px: a size w is 4 w PSX units wide (w GMod units), not w. The streak /
-- bolt drawer 0x8006F3D0 does the same (half width 164 w / (SZ >> 2)). MEASURED in the research copy: a test 0x03
-- sprite of size 40 (20) at view z 894 drew a 58 x 46 (29 x 23) px POLY_FT4 = 328 x 40 / (894 >> 2) exactly (the 1 x
-- reading gives 14.7). Every sprite, streak and bolt of these effects was drawn 4 x too small before.
M.SPRITE_UNITS = 4
-- GMod units across for a sprite / streak / bolt size w (the PSX byte).
function M.sizeUnits(w) return w * M.SPRITE_UNITS * 0.25 end

-- The vanilla 16-bit LCG (EXE 0x800AE8F0: x = x * 5 + 1), one per effect, seeded by the server (every client agrees).
local function rnd(st)
  st.seed = (st.seed * 5 + 1) % 65536
  return st.seed
end
local function rand(st, a) return math.floor(math.floor(rnd(st) / 256) * a / 256) end   -- ((x >> 8) * a) >> 8
local function trunc(x) if x < 0 then return -math.floor(-x) else return math.floor(x) end end

-- Ring templates (GAME DATA, EXE data 0x800B1xxx, 0x54 B each; drawer 0x8006FA10, ticker 0x8006FEE8).
-- A ring = 32 quads between an inner circle (radius ri, local z 0) and an outer one (radius ro, local z = z): flat
-- discs (z 0) or columns (z < 0 = up). Texture: page (768, 256) 4-bit, u around the ring (u .. u + du), v inner ->
-- outer (v .. v + dv); POLY_FT4 code 0x2E, tpage 0x3C = additive (B + F), texel x rgb / 128. Per tick: draw, then
-- z += dz, ro += dro, ri += dri, spin, dz *= 7/8, dro / dri *= 15/16 (truncated), rgb -= fade; life ticks in all.
M.RINGS = {
  column_a = {tex = "column_a", z = -200, ro = 128, ri = 128, spin = -2730, u = 40, v = 120, du = 31, dv = 23,
              rgb = {72, 72, 72}, fade = {4, 4, 4}, dz = -120, dro = -16, dri = -16, life = 16},       -- 0x800B193C
  column_b = {tex = "column_b", z = 0, ro = 128, ri = 128, spin = -2730, u = 40, v = 120, du = 31, dv = 22,
              rgb = {80, 80, 80}, fade = {5, 5, 5}, dz = -270, dro = -18, dri = -18, life = 16},       -- 0x800B1990
  burst_grow = {tex = "burst_blue", z = 0, ro = 200, ri = 0, spin = -91, u = 64, v = 0, du = 63, dv = 63,
                rgb = {60, 60, 80}, fade = {6, 6, 8}, dz = 0, dro = 48, dri = 53, life = 10},          -- 0x800B1A38
  burst_tilt = {tex = "burst_blue", z = 0, ro = 700, ri = 10, spin = -91, u = 64, v = 0, du = 63, dv = 63,
                rgb = {70, 70, 120}, fade = {6, 6, 10}, dz = 0, dro = -60, dri = 0, life = 10},        -- 0x800B1A8C
  burst_flat = {tex = "burst_green", z = 0, ro = 900, ri = 300, spin = -91, u = 64, v = 0, du = 63, dv = 63,
                rgb = {96, 96, 128}, fade = {6, 6, 8}, dz = 0, dro = -80, dri = -32, life = 16},       -- 0x800B1AE0
  -- [helper/spawnfx] the level-entry warp's flat glow (core/spawn_fx.lua): uv (40, 168) + (31, 23), CLUT 0x7CAC
  glow_disc = {tex = "glow_disc", z = 0, ro = 220, ri = 0, spin = 0, u = 40, v = 168, du = 31, dv = 23,
               rgb = {48, 48, 48}, fade = {2, 2, 2}, dz = 0, dro = 16, dri = 35, life = 20},           -- 0x800B1C28
}
M.SEGMENTS = 32              -- GAME DATA: template +0x0E
M.STAGGER = 6                -- EXE 0x8007028C: a count-n spawn delays copy k by delay + k x 6

-- Particle scripts (GAME DATA: kind table 0x800B175C, bytecode VM 0x80069BEC, ops 0x800A5C48). Only the ops these five
-- use. Sprites: POLY_FT4 centred on the point, w units wide, add (tpage 0x3C), texel x rgb / 128, UVs transposed (the
-- right-top corner takes (u, v + dv), EXE 0x80069B3C). op "streak" (0x34) draws a ribbon pos -> pos + 3 vel, w wide,
-- texture entry 0 (0x800B1B78: the white glow, CLUT 0x7CAC, tpage 0x7C = B + F/4, raw texels).
local S = {}
M.SCRIPTS = S
S[0x0B] = {{"rgb", 0, 0, 0}, {"size", 3, 3}, {"vel", 256, 128}, {"loop", 10, 6}, {"streak"}, {"move"}, {"endloop"}}
S[0x0C] = {{"rgb", 0, 0, 0}, {"size", 6, 8}, {"vel", 256, 128}, {"loop", 20, 10}, {"streak"}, {"move"}, {"endloop"}}
S[0x29] = {{"tex", "spark"}, {"rgb", 110, 110, 110}, {"fade", 3, 4}, {"size", 20, 40}, {"jitter", 128, 64},
           {"vel", 100, 50}, {"loop", 20, 10}, {"move"}, {"grow", 3768}, {"slow", 3768}, {"endloop"}}
S[0x2A] = {{"tex", "spark"}, {"rgb", 110, 110, 110}, {"fade", 4, 4}, {"size", 40, 44}, {"vel", 128, 64},
           {"loop", 10, 6}, {"move"}, {"grow", 3481}, {"slow", 3276}, {"endloop"}}
S[0x2B] = {{"tex", "puff"}, {"rgb", 48, 48, 48}, {"fade", 2}, {"jitter", 48, 24}, {"size", 60, 40},
           {"vel", 32, 16}, {"loop", 4, 3}, {"loop", 2, 2}, {"grow", 3891}, {"move"}, {"endloop"}, {"slow", 3686},
           {"endloop"}}
-- [helper/victory] the stage-clear sparkle kinds (GAME DATA 0x800B1238 / 0x800B1280 / 0x800B12DC / 0x800B1324, decoded
-- with the same VM ops): 0x2C / 0x2E = 0x2A's spark through CLUT 10 (gold) / 11 (pink), 0x2C smaller (30 + r34) and
-- both slowed by 3481 (0x2A: 3276); 0x2D / 0x2F = 0x2B's puff through CLUT 10 / 11, 0x2D spread wider (80 / 40) and
-- bigger (60 + r60), slowed by 3481 (0x2F: 3686 like 0x2B).
S[0x2C] = {{"tex", "spark_gold"}, {"rgb", 110, 110, 110}, {"fade", 4, 4}, {"size", 30, 34}, {"vel", 128, 64},
           {"loop", 10, 6}, {"move"}, {"grow", 3481}, {"slow", 3481}, {"endloop"}}
S[0x2E] = {{"tex", "spark_pink"}, {"rgb", 110, 110, 110}, {"fade", 4, 4}, {"size", 40, 44}, {"vel", 128, 64},
           {"loop", 10, 6}, {"move"}, {"grow", 3481}, {"slow", 3481}, {"endloop"}}
S[0x2D] = {{"tex", "puff_gold"}, {"rgb", 48, 48, 48}, {"fade", 2}, {"jitter", 80, 40}, {"size", 60, 60},
           {"vel", 32, 16}, {"loop", 4, 3}, {"loop", 2, 2}, {"grow", 3891}, {"move"}, {"endloop"}, {"slow", 3481},
           {"endloop"}}
S[0x2F] = {{"tex", "puff_pink"}, {"rgb", 48, 48, 48}, {"fade", 2}, {"jitter", 48, 24}, {"size", 60, 40},
           {"vel", 32, 16}, {"loop", 4, 3}, {"loop", 2, 2}, {"grow", 3891}, {"move"}, {"endloop"}, {"slow", 3686},
           {"endloop"}}
-- [helper/victorysparkle] the victory pose's sparkle bursts, effect list 0x103 (GAME DATA kind scripts 0x800B10A0 /
-- 0x800B0FA0 / 0x800B04BC, decoded with the VM ops; MEASURED in the research copy, docs/victory.md):
-- 0x28 = a gold star (uv (128, 56) + 39, CLUT 10, add) that twinkles: op 0x1F u += 40 / -40 flips it between the "+"
--        and the "x" frame every tick; rgb 128 fading 2 a tick, size 24 + r40, spread x / z +-24 and y +-16, it rises
--        (vy rand(28) - 36) and falls back (vy + 2 a tick); then fade 8 and a tiny size 3 + r6 for 3 + r5 more pairs
-- 0x26 = an invisible emitter (no texture, rgb 0) that draws a gold streak each tick (op 0x34 entry 4: the spark rect
--        through CLUT 0x7EAC, B + F/4, raw texels), 5 wide, then 3, then 2, flying out at rand(96) - 48 per axis
-- 0x03 = a soft white glow (uv (128, 0) + 31, CLUT 2 = 0x7CAC, op 0x2D: tpage 0x7C = B + F/4), rgb 80 fading 4
S[0x28] = {{"tex", "star_gold"}, {"rgb", 128, 128, 128}, {"size", 24, 40}, {"jitter3", 48, 24, 32, 16, 48, 24},
           {"vel3", 24, 12, 28, 36, 24, 12}, {"fade", 2},
           {"loop", 5, 4}, {"move"}, {"u", 40}, {"accel", 0, 2, 0}, {"grow", 3686}, {"move"}, {"u", -40},
           {"grow", 3686}, {"accel", 0, 2, 0}, {"slow", 3686}, {"endloop"},
           {"fade", 8}, {"size", 3, 6},
           {"loop", 3, 5}, {"move"}, {"u", 40}, {"accel", 0, 1, 0}, {"move"}, {"u", -40}, {"endloop"}}
S[0x26] = {{"wh", 5, 0}, {"vel", 96, 48}, {"loop", 2, 3}, {"streak", 4}, {"move"}, {"endloop"},
           {"wh", 3, 0}, {"slow", 3276}, {"loop", 2, 3}, {"streak", 4}, {"move"}, {"endloop"},
           {"wh", 2, 0}, {"slow", 3276}, {"loop", 2, 3}, {"streak", 4}, {"move"}, {"endloop"}}
S[0x03] = {{"tex", "smoke"}, {"blend", "quarter"}, {"rgb", 80, 80, 80}, {"fade", 4}, {"jitter", 20, 10},
           {"size", 48, 26}, {"vel", 32, 16}, {"loop", 9, 5}, {"grow", 3891}, {"move"}, {"slow", 3686}, {"endloop"}}
-- Op 0x1F frames: the texture a "tex" base shows after its u moved by n (u += 40 = the next rect to the right).
M.UFRAMES = {star_gold = {[0] = "star_gold", [40] = "star_gold2"}}
-- Op 0x34 streak texture entries (0x800B1B78 + 8 n): 0 = the grey streak, 4 = the gold spark (CLUT 0x7EAC).
M.STREAK_TEX = {[0] = "streak", [4] = "spark_gold"}
-- Effect lists (GAME DATA, 0x800B1828 + (id - 0x100) x 4): {kind, count, random extra}; count = n + rand(extra).
M.LISTS = {
  [0x108] = {{0x0B, 12, 4}},
  [0x109] = {{0x0C, 12, 4}},
  [0x112] = {{0x2A, 12, 4}, {0x2B, 6, 2}, {0x0B, 6, 0}},
  -- [helper/victory] the stage-clear sparkle (0x800B1728: {kind, dy 0, n, extra} x 6, kind 0 ends): gold, blue and
  -- pink sparks, 5 each, and 2 puffs of each colour
  [0x119] = {{0x2C, 5, 0}, {0x2A, 5, 0}, {0x2E, 5, 0}, {0x2D, 2, 0}, {0x2B, 2, 0}, {0x2F, 2, 0}},
  -- [helper/victorysparkle] the victory pose's bursts (0x800B1570: {kind, dy, n, extra}); the 4th field is dy (PSX,
  -- y down: 0x26 starts 64 above the burst centre, EXE 0x8006978C adds it)
  [0x103] = {{0x28, 14, 8}, {0x26, 10, 2, -64}, {0x03, 8, 2}},
}
-- Texture rects in the effect page (GAME DATA, disc entry 1; builder/catchfx.py writes materials/spikegmod/fx/*).
-- size = the exported square (power of two), the rect sits at its top left.
M.TEX = {
  spark = {u = 0, v = 0, du = 47, dv = 47, size = 64},      -- page u 192, v 0, CLUT 0x7DAC
  puff = {u = 0, v = 0, du = 63, dv = 63, size = 64},       -- page u 120, v 120, CLUT 0x7DAC
  streak = {u = 0, v = 0, du = 47, dv = 47, size = 64},     -- page u 192, v 0, CLUT 0x7CAC
  bolt = {u = 0, v = 0, du = 39, dv = 27, size = 64},       -- [helper/spawnfx] streak entry 3: page u 0, v 136, CLUT 0x7E2C
  -- [helper/victory] the sparkle's gold / pink copies (CLUT 10 / 11), same rects as spark / puff
  spark_gold = {u = 0, v = 0, du = 47, dv = 47, size = 64},
  spark_pink = {u = 0, v = 0, du = 47, dv = 47, size = 64},
  puff_gold = {u = 0, v = 0, du = 63, dv = 63, size = 64},
  puff_pink = {u = 0, v = 0, du = 63, dv = 63, size = 64},
  -- [helper/victorysparkle] the burst's star (2 frames) and glow
  star_gold = {u = 0, v = 0, du = 39, dv = 39, size = 64},
  star_gold2 = {u = 0, v = 0, du = 39, dv = 39, size = 64},
  smoke = {u = 0, v = 0, du = 31, dv = 31, size = 32},
}

-- ---------------------------------------------------------------- spawning
local function addRing(st, name, delay, normal)
  local t = M.RINGS[name]
  st.nextId = st.nextId + 1
  st.rings[#st.rings + 1] = {id = st.nextId, name = name, tex = t.tex, delay = delay, life = t.life, z = t.z,
    ro = t.ro, ri = t.ri, spin = t.spin, dz = t.dz, dro = t.dro, dri = t.dri, rgb = {t.rgb[1], t.rgb[2], t.rgb[3]},
    normal = normal}
end

-- EXE 0x80070130: a count-n spawn gives copy k (k = n-1 .. 0) the delay delay + k x 6.
local function addRings(st, name, count, delay, normal)
  for k = count - 1, 0, -1 do addRing(st, name, delay + k * M.STAGGER, normal) end
end

-- [helper/victorysparkle] st.pool = n: a fixed pool like vanilla's (100 slots at 0x800B9900, EXE 0x80069548): a
-- round-robin cursor takes the next free slot after it; with none free it takes the next slot anyway (its byte +2 is 0:
-- none of these scripts sets it) and the particle there is gone. Without st.pool the list just grows (as before).
local function poolSlot(st)
  local n = st.pool
  for _ = 1, n do
    st.cursor = (st.cursor + 1) % n
    local q = st.slots[st.cursor + 1]
    if not q or not q.alive then return st.cursor + 1 end
  end
  st.cursor = (st.cursor + 1) % n
  return st.cursor + 1
end

local function addParticle(st, kind, pos)
  st.nextId = st.nextId + 1
  local p = {id = st.nextId, kind = kind, script = S[kind], pc = 1, stack = {}, wait = 0,
    pos = pos and {pos[1], pos[2], pos[3]} or {0, 0, 0}, vel = {0, 0, 0}, w = 0, h = 0, rgb = {0, 0, 0}, fade = 0,
    hold = false, alive = true}
  if st.pool then
    st.slots, st.cursor = st.slots or {}, st.cursor or 0
    local i = poolSlot(st)
    if st.slots[i] then st.slots[i].alive = false end
    st.slots[i] = p
  else
    st.parts[#st.parts + 1] = p
  end
end

-- EXE 0x800696EC: an effect list; count = n + ((rand >> 8) x extra >> 8) per entry (the extra 0 still draws).
-- origin (PSX, from the effect centre; [helper/victorysparkle]) = where the list spawns, + each entry's dy (y).
local function addList(st, id, origin)
  local o = origin or {0, 0, 0}
  for _, e in ipairs(M.LISTS[id]) do
    local n = e[2] + rand(st, e[3])
    for _ = 1, n do addParticle(st, e[1], {o[1], o[2] + (e[4] or 0), o[3]}) end
  end
end

-- EXE 0x8006ED78(pos, 1, r, 0): a sphere, 15 ticks, grey life x 6, radius (7 r + target) / 8 per tick.
-- r < 0: starts at -r, target 0 (the capture: -600). r >= 0: starts at r >> 2, target r ([helper/spawnfx]: 240).
local function addSphere(st, r)
  r = r or -600
  local start, target = -r, 0
  if r >= 0 then start, target = math.floor(r / 4), r end
  st.nextId = st.nextId + 1
  st.spheres[#st.spheres + 1] = {id = st.nextId, r = start, target = target, life = 15}
end

-- [helper/spawnfx] Bolts (EXE spawn 0x80070B70, tick + draw 0x80070D94): a pool of 8 (0x800BB840, 0x1C each, the
-- next slot wraps: a 9th bolt overwrites the oldest). spawn(centre, 0, 0x101, len): type entry 1 of 0x800B2054 =
-- {streak texture entry 3, width 6, jitter 64}; life 7; start s = ((r >> 8) - 128) len >> 8 (x, z), -(r >> 8) len >> 8
-- (y), then flag 0x100: y = ((r >> 8) - 128) len >> 8 and end e = -s; a jitter seed (r >> 8) << 4. The bolt keeps a
-- POINTER to its centre (drawn where the centre is now, st.boltCentre). Each tick, life > 0: points k = life .. 0 at
-- (s k + (s + e)(7 - k)) / 7 (the far end is s, k = 0 is the centre), the inner ones (0 < k < life) moved by
-- ((signed byte 8-15 of x) - 128) x 64 >> 8 per axis from a local LCG x = x 5 + 1 started at the seed every tick (the
-- same zigzag every tick; always -64 .. -1: EXE as is); drawn only on odd life (7, 5, 3, 1: it flickers) as one
-- streak polyline (0x8006F3D0: u spread along it, v across, w = 6, raw texels, tpage 0x3C = additive); life - 1.
M.BOLT = {pool = 8, life = 7, width = 6, jitter = 64, tex = "bolt"}
local function asr(x, n) return math.floor(x / 2 ^ n) end
local function addBolt(st, len)
  st.bolts = st.bolts or {}
  st.boltNext = st.boltNext or 0
  local seed = math.floor(rnd(st) / 256) * 16
  local function r8() return math.floor(rnd(st) / 256) end
  local s = {}
  s[1] = asr((r8() - 128) * len, 8)
  s[2] = asr(-r8() * len, 8)
  s[3] = asr((r8() - 128) * len, 8)
  s[2] = asr((r8() - 128) * len, 8)                     -- flag 0x100 (0x80070C7C): y again, symmetric
  st.nextId = st.nextId + 1
  st.bolts[st.boltNext + 1] = {id = st.nextId, life = M.BOLT.life, seed = seed, s = s, e = {-s[1], -s[2], -s[3]}}
  st.boltNext = (st.boltNext + 1) % M.BOLT.pool
end

local function boltJitter(x)
  x = x * 5 + 1
  local b = math.floor(x / 256) % 256
  if b >= 128 then b = b - 256 end
  return x % 65536, asr((b - 128) * M.BOLT.jitter, 8)
end

-- The points of a bolt at its current life (relative to its centre), k = life .. 0.
function M.boltPoints(b)
  local pts, x = {}, b.seed
  local far = {b.s[1] + b.e[1], b.s[2] + b.e[2], b.s[3] + b.e[3]}
  for k = b.life, 0, -1 do
    local p = {}
    for a = 1, 3 do p[a] = trunc((b.s[a] * k + far[a] * (M.BOLT.life - k)) / M.BOLT.life) end
    if k > 0 and k < b.life then
      for a = 1, 3 do local j; x, j = boltJitter(x); p[a] = p[a] + j end
    end
    pts[#pts + 1] = p
  end
  return pts
end

local function boltsTick(st, out)
  if not st.bolts then return end
  local c = st.boltCentre or {0, 0, 0}
  for slot = 1, M.BOLT.pool do
    local b = st.bolts[slot]
    if b and b.life > 0 then
      if b.life % 2 == 1 then
        local pts = M.boltPoints(b)
        for _, p in ipairs(pts) do p[1], p[2], p[3] = p[1] + c[1], p[2] + c[2], p[3] + c[3] end
        out[#out + 1] = {id = b.id, pts = pts, w = M.BOLT.width}
      end
      b.life = b.life - 1
    end
  end
end

local function boltsLeft(st)
  for _, b in pairs(st.bolts or {}) do if b.life > 0 then return true end end
  return false
end

-- The effect countdown E (EXE 0x8006C6D4).
local function effectTick(st, e)
  if e == 30 then
    for i = 0, 2 do
      -- EXE 0x8006C74C: each axis (rand >> 4) & 0xFF0 (0 .. 4080), then 0x8001484C builds the ring frame from it
      local v = {}
      -- [helper/spawnfx] fixed: (r >> 4) & 0xFF0 keeps bits 8-15 of r (was bits 4-11)
      for a = 1, 3 do v[a] = math.floor(rnd(st) / 256) * 16 end
      addRings(st, "burst_tilt", 1, i, v)
    end
    addRings(st, "burst_flat", 1, 0, nil)
    addList(st, 0x112)
    addList(st, 0x108)
    addSphere(st, -600)
  elseif e == 5 then
    addRings(st, "burst_grow", 2, 3, nil)
  elseif e == 1 then
    for _ = 1, 20 do addParticle(st, 0x29) end
    addList(st, 0x112)
    addList(st, 0x109)
    addList(st, 0x108)
    addRings(st, "column_a", 1, 2, nil)
    addRings(st, "column_b", 1, 0, nil)
  end
end

-- ---------------------------------------------------------------- the particle VM (EXE 0x80069C8C..)
local function runScript(st, p, out)
  local sc = p.script
  while true do
    local op = sc[p.pc]
    if not op then p.alive = false; return end            -- op 4 (end)
    p.pc = p.pc + 1
    local k = op[1]
    if k == "tex" then p.tex, p.texBase, p.u = op[2], op[2], 0
    elseif k == "u" then                                                          -- op 0x1F ([helper/victorysparkle])
      p.u = (p.u or 0) + op[2]
      local fr = M.UFRAMES[p.texBase or ""]
      if fr and fr[p.u] then p.tex = fr[p.u] end
    elseif k == "blend" then p.blend = op[2]                                      -- op 0x2D: "quarter" = B + F/4
    elseif k == "wh" then p.w, p.h = op[2], op[3]                                 -- op 0x21 (no rand)
    elseif k == "jitter3" then                                                    -- op 0x09, its own a / b per axis
      for a = 1, 3 do p.pos[a] = p.pos[a] + rand(st, op[2 * a]) - op[2 * a + 1] end
    elseif k == "vel3" then                                                       -- op 0x13, its own a / b per axis
      for a = 1, 3 do p.vel[a] = rand(st, op[2 * a]) - op[2 * a + 1] end
    elseif k == "accel" then                                                      -- op 0x17: vel += (x, y, z)
      for a = 1, 3 do p.vel[a] = p.vel[a] + op[a + 1] end
    elseif k == "rgb" then p.rgb = {op[2], op[3], op[4]}
    elseif k == "fade" then p.fade = op[3] and op[2] + rand(st, op[3]) or op[2]   -- op 0x28 / 0x27 (no rand)
    elseif k == "size" then local s = op[2] + rand(st, op[3]); p.w, p.h = s, s     -- op 0x23
    elseif k == "jitter" then                                                     -- op 0x09
      for a = 1, 3 do p.pos[a] = p.pos[a] + rand(st, op[2]) - op[3] end
    elseif k == "vel" then                                                        -- op 0x13
      for a = 1, 3 do p.vel[a] = rand(st, op[2]) - op[3] end
    elseif k == "loop" then                                                       -- op 0x02
      p.stack[#p.stack + 1] = {pc = p.pc, n = op[2] + rand(st, op[3])}
    elseif k == "endloop" then                                                    -- op 0x03
      local top = p.stack[#p.stack]
      if top.n ~= 0 then top.n = top.n - 1 end
      if top.n ~= 0 then p.pc = top.pc else p.stack[#p.stack] = nil end
    elseif k == "grow" then                                                       -- op 0x24 (bytes, >> 12)
      p.w = math.floor(p.w * op[2] / 4096) % 256; p.h = math.floor(p.h * op[2] / 4096) % 256
    elseif k == "slow" then                                                       -- op 0x18 (s16, >> 12)
      for a = 1, 3 do p.vel[a] = math.floor(p.vel[a] * op[2] / 4096) end
    elseif k == "streak" then                                                     -- op 0x34
      out[#out + 1] = {from = {p.pos[1], p.pos[2], p.pos[3]},
                       to = {p.pos[1] + 3 * p.vel[1], p.pos[2] + 3 * p.vel[2], p.pos[3] + 3 * p.vel[3]}, w = p.w,
                       tex = M.STREAK_TEX[op[2] or 0] or "streak"}
    elseif k == "move" then p.hold = false; p.wait = 0; return                     -- op 0x0C: yield, move
    end
  end
end

local function particleTick(st, p, out)
  if p.wait > 0 then p.wait = p.wait - 1 else runScript(st, p, out) end
  if not p.alive then return end
  if not p.hold then for a = 1, 3 do p.pos[a] = p.pos[a] + p.vel[a] end end
  if p.fade > 0 then for a = 1, 3 do p.rgb[a] = math.max(0, p.rgb[a] - p.fade) end end
end

-- ---------------------------------------------------------------- state
function M.new(seed)
  return {seed = math.floor(tonumber(seed) or 0) % 65536, tick = 0, nextId = 0, rings = {}, parts = {}, spheres = {}}
end

-- The monkey copy at capture tick s (0-based): nil once gone (C = 0), else {sxz, sy (up), turn (turns)}.
function M.monkey(s)
  local c = M.TICKS - s
  if c <= 0 then return nil end
  if c >= M.SHRINK then return {sxz = 1, sy = 1, turn = 0} end
  local f = math.floor(c * 4096 / 9)                       -- EXE 0x8007C038: (c << 12) / 9
  return {sxz = f / 4096, sy = (8192 - f) / 4096, turn = 2 * f / 4096}
end

-- One 30 Hz tick. Returns what vanilla draws this tick: {rings, sprites, streaks, spheres, monkey}. Order inside a
-- frame (GUESS: capture logic, then particles, then rings): spawns, particles (drawn before their update, EXE
-- 0x80069C5C), rings (drawn, then updated, EXE 0x8006FF3C).
-- [helper/spawnfx] st.onTick(st, s) replaces the capture's timeline (core/spawn_fx.lua): no monkey copy then.
-- st.onAfter(st, s), if set, runs at the end of tick s (after the particle update).
function M.step(st)
  local s = st.tick
  local snap = {tick = s, rings = {}, sprites = {}, streaks = {}, spheres = {}, bolts = {}}
  if st.onTick then st.onTick(st, s)
  else
    local e = M.FX_START - s
    if e >= 1 and e <= M.FX_START then effectTick(st, e) end
    snap.monkey = M.monkey(s)
  end
  boltsTick(st, snap.bolts)
  local keep = {}
  local function one(p)
    if p.w > 0 and p.tex then
      snap.sprites[#snap.sprites + 1] = {id = p.id, tex = p.tex, pos = {p.pos[1], p.pos[2], p.pos[3]}, w = p.w,
                                         h = p.h * M.SPRITE_H, rgb = {p.rgb[1], p.rgb[2], p.rgb[3]}, blend = p.blend}
    end
    particleTick(st, p, snap.streaks)
    if p.alive then keep[#keep + 1] = p end
  end
  if st.pool then                       -- slot order (EXE 0x80069C4C walks the pool)
    for i = 1, st.pool do
      local p = st.slots and st.slots[i]
      if p then
        if p.alive then one(p) end
        if not p.alive then st.slots[i] = nil end
      end
    end
  else
    for _, p in ipairs(st.parts) do one(p) end
  end
  st.parts = keep
  keep = {}
  for _, r in ipairs(st.rings) do
    if r.delay > 0 then r.delay = r.delay - 1
    else
      r.life = r.life - 1
      snap.rings[#snap.rings + 1] = {id = r.id, name = r.name, tex = r.tex, z = r.z, ro = r.ro, ri = r.ri,
                                     spin = r.spin, rgb = {r.rgb[1], r.rgb[2], r.rgb[3]}, normal = r.normal}
      local t = M.RINGS[r.name]
      r.z, r.ro, r.ri = r.z + r.dz, r.ro + r.dro, r.ri + r.dri
      r.spin = trunc(r.spin * 7 / 8)
      r.dz = trunc(r.dz * 7 / 8)
      r.dro, r.dri = trunc(r.dro * 15 / 16), trunc(r.dri * 15 / 16)
      for a = 1, 3 do r.rgb[a] = r.rgb[a] - t.fade[a] end
    end
    if r.life > 0 then keep[#keep + 1] = r end
  end
  st.rings = keep
  keep = {}
  for _, sp in ipairs(st.spheres) do
    snap.spheres[#snap.spheres + 1] = {id = sp.id, r = sp.r, grey = sp.life * 6}   -- EXE 0x8006EE84
    sp.life = sp.life - 1
    sp.r = math.floor((7 * sp.r + sp.target) / 8)
    if sp.life > 0 then keep[#keep + 1] = sp end
  end
  st.spheres = keep
  if st.onAfter then st.onAfter(st, s) end   -- spawns after the particle update: first run on the next tick
  st.tick = s + 1
  return snap
end

-- True once nothing is left to draw (monkey gone, every ring / particle / sphere spent).
function M.done(st)
  return st.tick >= (st.ticks or M.TICKS) and #st.rings == 0 and #st.parts == 0 and #st.spheres == 0
    and not boltsLeft(st)
end

-- [helper/spawnfx] the building blocks, for other vanilla effects on the same systems (core/spawn_fx.lua).
M.rnd, M.rand, M.trunc = rnd, rand, trunc
M.addRings, M.addParticle, M.addList, M.addSphere, M.addBolt = addRings, addParticle, addList, addSphere, addBolt

-- ---------------------------------------------------------------- geometry helpers (pure)
-- Ring frame: the default matrix (EXE 0x800B1BB0, rows (1,0,0) (0,0,1) (0,-1,0)) maps local z to world y (down), so
-- flat rings lie level and columns rise (z < 0 = up). A random normal n (PSX) gives the look-at frame of 0x8001484C:
-- local z along -n. Returns world PSX axes ex, ey, ez of the ring's local frame.
local function norm(v)
  local l = math.sqrt(v[1] * v[1] + v[2] * v[2] + v[3] * v[3])
  if l < 1e-9 then return {0, 0, 1} end
  return {v[1] / l, v[2] / l, v[3] / l}
end
local function cross(a, b) return {a[2] * b[3] - a[3] * b[2], a[3] * b[1] - a[1] * b[3], a[1] * b[2] - a[2] * b[1]} end
function M.frame(normal)
  if not normal then return {1, 0, 0}, {0, 0, -1}, {0, 1, 0} end
  local ez = norm({-normal[1], -normal[2], -normal[3]})
  local up = math.abs(ez[2]) > 0.99 and {0, 0, 1} or {0, 1, 0}
  local ex = norm(cross(up, ez))
  local ey = cross(ez, ex)
  return ex, ey, ez
end

-- The 33 x 2 ring points (PSX, relative to the centre) and u / v per point, EXE 0x8006FB1C: angle a from 4096 down
-- to 0 in 4096 / 32 steps; inner (cos a ri, sin a ri, 0), outer (cos a ro, sin a ro, z); the spin turns local x / y.
-- u_k = u + k du / 32 (k from the first point), v = v (inner) / v + dv (outer).
function M.ringPoints(r)
  local t = M.RINGS[r.name]
  local ex, ey, ez = M.frame(r.normal)
  local sp = r.spin * 2 * math.pi / 4096
  local cs, sn = math.cos(sp), math.sin(sp)
  local pts = {}
  local n = M.SEGMENTS
  for k = 0, n do
    local a = (4096 - k * 4096 / n) * 2 * math.pi / 4096
    local ca, sa = math.cos(a), math.sin(a)
    local function at(rad, z)
      local x, y = ca * rad, sa * rad
      x, y = x * cs - y * sn, x * sn + y * cs
      return {ex[1] * x + ey[1] * y + ez[1] * z, ex[2] * x + ey[2] * y + ez[2] * z, ex[3] * x + ey[3] * y + ez[3] * z}
    end
    pts[#pts + 1] = {inner = at(r.ri, 0), outer = at(r.ro, r.z), u = math.floor(k * t.du / n)}
  end
  return pts, t
end

-- Exported square side per ring texture (builder/catchfx.py TEXTURES).
M.RING_TEX_SIZE = {column_a = 32, column_b = 32, burst_blue = 64, burst_green = 64, glow_disc = 32}

-- Render-only blend of two tick snapshots (like helper/smooth): the objects of a, moved toward b where b still has
-- them (rings, sprites, spheres by id); streaks and the monkey step with a. f in [0, 1].
local function lerp(x, y, f) return x + (y - x) * f end
local function lerp3(x, y, f) return {lerp(x[1], y[1], f), lerp(x[2], y[2], f), lerp(x[3], y[3], f)} end
local function byId(list)
  local t = {}
  for _, o in ipairs(list) do t[o.id] = o end
  return t
end
function M.blend(a, b, f)
  if not b or f <= 0 then return a end
  local out = {tick = a.tick + f, rings = {}, sprites = {}, streaks = a.streaks, spheres = {}, monkey = a.monkey,
               bolts = a.bolts}
  local br, bs, bp = byId(b.rings), byId(b.sprites), byId(b.spheres)
  for _, r in ipairs(a.rings) do
    local o = br[r.id]
    out.rings[#out.rings + 1] = o and {id = r.id, name = r.name, tex = r.tex, normal = r.normal,
      z = lerp(r.z, o.z, f), ro = lerp(r.ro, o.ro, f), ri = lerp(r.ri, o.ri, f), spin = lerp(r.spin, o.spin, f),
      rgb = lerp3(r.rgb, o.rgb, f)} or r
  end
  for _, s in ipairs(a.sprites) do
    local o = bs[s.id]
    out.sprites[#out.sprites + 1] = o and {id = s.id, tex = s.tex, pos = lerp3(s.pos, o.pos, f),
      w = lerp(s.w, o.w, f), h = lerp(s.h, o.h, f), rgb = lerp3(s.rgb, o.rgb, f), blend = s.blend} or s
  end
  for _, s in ipairs(a.spheres) do
    local o = bp[s.id]
    out.spheres[#out.spheres + 1] = o and {id = s.id, r = lerp(s.r, o.r, f), grey = lerp(s.grey, o.grey, f)} or s
  end
  return out
end

-- PSX offset (y down) -> GMod offset (x, z, -y) x 0.25 (the exporter's axes and scale).
M.SCALE = 0.25
function M.toGmod(p) return p[1] * M.SCALE, p[3] * M.SCALE, -p[2] * M.SCALE end

return M
