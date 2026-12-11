-- The Stun Club's glow (pure logic, no GMod calls). Glue: spikegmod/gadget_draw.lua (translucent pass).
--
-- VANILLA (EXE, static disassembly of research/captures/gadget_club_ram.bin, helper/clubglow 2026-12-10; research/NOTES.md
-- "Club glow"): the club draw 0x8009ABF4 projects the blade (item 9) and then calls 0x8002020C(v8, v9, size, 0x00FF8080)
-- with the blade's projected vertices 8 = (0, 208, 0) (the tip) and 9 = (0, 1, 0) (the base) (projector output
-- 0x800E7D00 + 8k: sx, sy, sz). 0x8002020C adds six semi-transparent gouraud quads (POLY_G4 code 0x3A behind a draw-mode
-- word 0xE1000220: semi-transparency mode 1 = additive B + F) around the screen line tip -> base: colour (128, 128, 255)
-- on the line, black (adds nothing) at the outer edges, so a soft blue band that fades out. Widths are size x H / sz on
-- screen, i.e. `size` PSX units at the blade's depth:
--   tip: half width 0.75 size, a cap 0.375 size past the tip;  base: half width size, a cap 0.5 size past the base.
-- size = 24 + triangle(counter & 31) (0..16, up 16 ticks then down 16), counter = the 30 Hz logic counter u32
-- 0x800EC350: a pulse 24..40 with a period of 32 ticks (EXE 0x8009AD00..0x8009AD30).
-- Depth: put in the ordering table at min(sz) / 4 - 20 (when >= 21): drawn as if 80 PSX nearer than the blade, so it
-- lies over the blade and anything within 80 PSX in front of it. Here: every vertex moved toward the eye by that much
-- along its own view ray (same spot on screen). The vanilla gadget menu shows it (research/captures/gadget_vram.npy,
-- both frame buffers: white blade core in a blue-violet haze).
--
-- spike_club_glow (client): 0 = no glow (the port before helper/clubglow, NOT vanilla), 1 = vanilla (default),
-- 2 / 3 = stronger and wider, a little more during a swing (NOT VANILLA, CHOICE).
local M = {}

M.CVAR = "spike_club_glow"
M.DEFAULT = 1
M.MAX = 3
M.U = 0.25                              -- GMod units per PSX unit (exporter scale)
M.COLOUR = {128, 128, 255}              -- EXE: a3 = 0x00FF8080 (GPU colour word: r 0x80, g 0x80, b 0xFF)
M.SIZE_BASE = 24                        -- EXE 0x8009AD24: + 0x18
M.PULSE_MASK = 31                       -- EXE 0x8009AD08: & 0x1F, folded at 16 (sltiu 0x11; 32 - x)
M.TIP_W, M.TIP_CAP = 0.75, 0.375        -- EXE 0x8002031C..: 3 size / 4 (>> 14 of 3 x), cap >> 15
M.BASE_W, M.BASE_CAP = 1.0, 0.5         -- EXE 0x800203B8..: size (>> 12), cap >> 13
M.BIAS = 80                             -- EXE 0x800202C4: OT index - 20 (index = sz / 4) = 80 PSX nearer
M.BIAS_KEEP = 0.5                       -- GUESS: never pull a vertex more than half way to the eye (camera very close)

-- Blade line in the hand frame (PSX): blade origin (16, 74, -8) + s * vertex, s = blade scale (0.5 at rest, the
-- exported mesh; builder/gadgetmodels.py BLADE_T / BLADE_SCALE). Vertex 8 = (0, 208, 0) tip, vertex 9 = (0, 1, 0) base.
M.BLADE_T = {16, 74, -8}
M.V_TIP, M.V_BASE = 208, 1
M.REST_SCALE = 0.5

-- NOT VANILLA (CHOICE): levels 2 and 3. bright multiplies the band colour (clamped at 255), width its size, swing is
-- an extra colour factor while the club is being swung or spun.
M.LEVELS = {
  [1] = {bright = 1.0, width = 1.0, swing = 1.0},     -- vanilla
  [2] = {bright = 1.3, width = 1.2, swing = 1.2},
  [3] = {bright = 1.6, width = 1.4, swing = 1.2},
}

-- ConVar value -> level 0..3 (whole numbers; anything else is clamped / rounded down).
function M.level(v)
  v = tonumber(v) or M.DEFAULT
  v = math.floor(v)
  if v < 0 then return 0 end
  if v > M.MAX then return M.MAX end
  return v
end

-- Pulse size (PSX units) for a 30 Hz counter value.
function M.size(counter)
  local a = math.floor(counter) % (M.PULSE_MASK + 1)
  if a > 16 then a = 32 - a end
  return M.SIZE_BASE + a
end

-- Band colour {r, g, b} for a level (nil at 0) and whether the club is mid-swing.
function M.colour(lv, swinging)
  local L = M.LEVELS[lv]
  if not L then return nil end
  local k = L.bright * (swinging and L.swing or 1)
  local c = {}
  for i = 1, 3 do c[i] = math.min(255, math.floor(M.COLOUR[i] * k + 0.5)) end
  return c
end

-- Tip and base of the blade line in the gadget model's frame (GMod units: x fwd, y left, z up). The model frame is
-- the PSX hand frame through the exporter's axes C = (x, z, -y) x 0.25 (builder/apeexport.py C; the compiled .vvd is
-- exactly that mesh, builder/tests/test_gadgetmodels.py).
function M.toModel(p) return {p[1] * M.U, p[3] * M.U, -p[2] * M.U} end
function M.line(scale)
  scale = scale or M.REST_SCALE
  local t = M.BLADE_T
  return M.toModel({t[1], t[2] + M.V_TIP * scale, t[3]}), M.toModel({t[1], t[2] + M.V_BASE * scale, t[3]})
end

-- ------------------------------------------------------------------------------------------------ vector helpers
local function add(a, b) return {a[1] + b[1], a[2] + b[2], a[3] + b[3]} end
local function sub(a, b) return {a[1] - b[1], a[2] - b[2], a[3] - b[3]} end
local function mul(a, k) return {a[1] * k, a[2] * k, a[3] * k} end
local function dot(a, b) return a[1] * b[1] + a[2] * b[2] + a[3] * b[3] end
local function cross(a, b) return {a[2] * b[3] - a[3] * b[2], a[3] * b[1] - a[1] * b[3], a[1] * b[2] - a[2] * b[1]} end
local function len(a) return math.sqrt(dot(a, a)) end
local function unit(a) local l = len(a) if l < 1e-9 then return nil end return mul(a, 1 / l) end
M.vec = {add = add, sub = sub, mul = mul, dot = dot, cross = cross, len = len, unit = unit}

-- The band as triangles, in world space. tip, base, eye = {x, y, z} (world, GMod units); size = PSX units (pulse x
-- level width). Returns a list of triangles {{pos, lit}, {pos, lit}, {pos, lit}} with lit 1 on the bright line and
-- 0 at the faded edges (the caller multiplies the colour), or {} when the blade is seen end-on.
-- Quads in the EXE's vertex order (v0, v1, v2, v3), split as the GPU does: (v0, v1, v2) and (v1, v2, v3).
function M.build(tip, base, eye, size, opt)
  opt = opt or {}
  local mid = mul(add(tip, base), 0.5)
  local view = unit(sub(mid, eye))
  if not view then return {} end
  local d = sub(base, tip)                            -- screen direction tip -> base (the EXE's v9 - v8)
  local n = unit(sub(d, mul(view, dot(d, view))))     -- that direction in the screen plane
  if not n then return {} end
  local p = unit(cross(view, n))                      -- across the line, in the screen plane
  local s = size * (opt.unit or M.U)              -- opt.unit: camera units per PSX unit (the gadget menu: 1)
  local w1, e1, w2, e2 = M.TIP_W * s, M.TIP_CAP * s, M.BASE_W * s, M.BASE_CAP * s
  local P1, P2 = tip, base
  local quads = {}
  for _, sg in ipairs({1, -1}) do
    local ps = mul(p, sg)
    quads[#quads + 1] = {{P1, 1}, {add(P1, mul(ps, w1)), 0}, {P2, 1}, {add(P2, mul(ps, w2)), 0}}          -- side
    local c1 = sub(P1, mul(n, e1))
    quads[#quads + 1] = {{c1, 0}, {add(c1, mul(ps, e1)), 0}, {P1, 1}, {add(P1, mul(ps, w1)), 0}}          -- tip cap
    local c2 = add(P2, mul(n, e2))
    quads[#quads + 1] = {{sub(P2, mul(ps, w2)), 0}, {P2, 1}, {sub(c2, mul(ps, e2)), 0}, {c2, 0}}          -- base cap
  end
  local bias = (opt.bias == nil) and M.BIAS * (opt.unit or M.U) or opt.bias
  local function pull(q)
    if bias <= 0 then return q end
    local r = sub(q, eye)
    local l = len(r)
    if l < 1e-6 then return q end
    local k = math.max(1 - bias / l, M.BIAS_KEEP)
    return add(eye, mul(r, k))
  end
  local tris = {}
  for _, q in ipairs(quads) do
    for _, t in ipairs({{1, 2, 3}, {2, 3, 4}}) do
      tris[#tris + 1] = {{pull(q[t[1]][1]), q[t[1]][2]}, {pull(q[t[2]][1]), q[t[2]][2]}, {pull(q[t[3]][1]), q[t[3]][2]}}
    end
  end
  return tris
end

-- Everything one frame's draw needs, or nil (level 0 / nothing to draw). counter = the 30 Hz logic counter;
-- toWorld(p) maps a model-frame point to world space (the club prop's own transform); scale = the blade scale s
-- (core/swing.lua bladeScale; the glow's tip is the blade's tip vertex, so it grows with the blade); opt as M.build.
function M.plan(lv, counter, swinging, toWorld, eye, scale, opt)
  local L = M.LEVELS[lv]
  if not L then return nil end
  local tip, base = M.line(scale)
  local tris = M.build(toWorld(tip), toWorld(base), eye, M.size(counter) * L.width, opt)
  if #tris == 0 then return nil end
  return {colour = M.colour(lv, swinging), tris = tris}
end

return M
