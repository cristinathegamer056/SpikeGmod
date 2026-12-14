-- [helper/netsway] The Time Net's sway (vanilla): the bag trails the hand when Spike runs, jumps, lands or turns,
-- and hangs a little at rest. Pure Lua (no GMod calls), tested in tests/lua/test_net_sway.lua against write traces of
-- the research copy (docs/netsway.md, research/NOTES.md "Net sway").
--
-- EXE (net draw 0x80098FEC, once per drawn frame = once per 30 Hz tick, MEASURED 1199 draws in 2 traces):
--   P = hand * (0, 192, 0)                      RotTrans with the hand's world matrix 0x800F4910 (point near the bag)
--   s = clamp((prev - P) << 6, +-0x1000)         per axis; y gets + 0x400 BEFORE the clamp (PSX y is down: a droop)
--   prev = P                                     0x800F5180..84 (s at 0x800F5188..8C); no decay, no smoothing
--   M1 = hand (the handle)
--   M2 = CompMatrix(hand, [Rz(180) | (24, 184, 0)]); column 0 += s; MatrixNormal      (the bag)
--   M3 = CompMatrix(M2, [I | (96, 0, 0)]);           column 0 += s >> 1; MatrixNormal (the tip)
-- MatrixNormal (0x800302D0) keeps ROW 1: r2 = r0 x r1 >> 12, r0 = r1 x r2 >> 12, each row scaled to 4096 by
-- 0x80030210 (inverse square root table at 0x800A9C14 = floor(32768 / sqrt(i + 64)), i = 0..191: a formula, checked
-- against the RAM capture; no game data here). Row 2 is never read: the z part of s is lost (see "GMod frames"). prev is only written by this draw: while the net is not drawn (another
-- gadget held, idle fidget) it goes stale, and the first draw after re-equipping jerks (one tick, clamped: MEASURED
-- s = (-4096, 4096, 4096) on the equip tick of trace 2).
--
-- Matrices are PSX style: {m = {9 numbers, row-major, 4096 = 1.0}, t = {x, y, z}} in PSX units, y down.
-- exact = true reproduces the GTE integer maths bit for bit (the traces); the GMod glue uses floats (exact = false).
local M = {}

M.POINT = {0, 192, 0}        -- 0x800A6830 (EXE data): the hand point whose motion drives the sway
M.BAG = {24, 184, 0}         -- 0x800991B4..: M2 translation (hand frame)
M.BAG_ROT_Z = 0x800          -- 0x800A6838 = (0, 0, 0x800): Rz(180 deg)
M.TIP = {96, 0, 0}           -- 0x80099254..: M3 translation (bag frame)
M.SHIFT = 6                  -- (prev - P) << 6
M.BIAS_Y = 0x400             -- + 0x400 on y before the clamp (0x800990A0)
M.LIMIT = 0x1000             -- clamp +-4096 (= 1.0)
M.GAP_TICKS = 3              -- CHOICE (port only): not drawn for more than 3 ticks while holding ANY gadget = out of
                             -- view / first person: start over (prev = P, no jerk). Vanilla always draws Spike.

local floor, sqrt = math.floor, math.sqrt

-- Inverse square root table of 0x80030210 (EXE 0x800A9C14, 192 entries), as its formula.
M.TAB = {}
for i = 0, 191 do M.TAB[i] = floor(32768 / sqrt(i + 64)) end

local function s16(x) return (x + 0x8000) % 0x10000 - 0x8000 end
local function sat16(x) if x > 32767 then return 32767 elseif x < -32768 then return -32768 end return x end
local function clamp(x) if x > M.LIMIT then return M.LIMIT elseif x < -M.LIMIT then return -M.LIMIT end return x end
local function sh12(x, exact) if exact then return floor(x / 4096) end return x / 4096 end
M.s16 = s16

-- P = hand * v (RotTrans, 0x80031230: MVMVA sf=1, IR saturated to 16 bits when exact).
function M.point(hand, exact, v)
  v = v or M.POINT
  local m, t, out = hand.m, hand.t, {}
  for i = 0, 2 do
    local r = t[i + 1] + sh12(m[3 * i + 1] * v[1] + m[3 * i + 2] * v[2] + m[3 * i + 3] * v[3], exact)
    out[i + 1] = exact and sat16(r) or r
  end
  return out
end

-- s from the previous and the current P (prev = nil: the bias alone).
function M.sway(prev, P)
  if not prev then return {0, M.BIAS_Y, 0} end
  local k = 2 ^ M.SHIFT
  return {clamp((prev[1] - P[1]) * k), clamp((prev[2] - P[2]) * k + M.BIAS_Y), clamp((prev[3] - P[3]) * k)}
end

-- CompMatrix (0x8002FF50): R = A.R * B.R >> 12; t = A.R * B.t >> 12 + A.t (B.t x / y read as 16 bits).
function M.comp(A, B, exact)
  local a, b, r = A.m, B.m, {}
  for i = 0, 2 do
    for j = 0, 2 do
      local v = sh12(a[3 * i + 1] * b[j + 1] + a[3 * i + 2] * b[j + 4] + a[3 * i + 3] * b[j + 7], exact)
      r[3 * i + j + 1] = exact and sat16(v) or v
    end
  end
  local bt = B.t
  local bx, by = bt[1], bt[2]
  if exact then bx, by = s16(bx), s16(by) end
  local t = {}
  for i = 0, 2 do
    t[i + 1] = sh12(a[3 * i + 1] * bx + a[3 * i + 2] * by + a[3 * i + 3] * bt[3], exact) + A.t[i + 1]
  end
  return {m = r, t = t}
end

local function cross(a, b, exact)
  return {sh12(a[2] * b[3] - a[3] * b[2], exact), sh12(a[3] * b[1] - a[1] * b[3], exact),
          sh12(a[1] * b[2] - a[2] * b[1], exact)}
end

-- 0x80030210: v scaled to length 4096 (exact: the GTE's SQR / LZCS / table / GPF steps).
function M.vnorm(v, exact)
  if not exact then
    local l = sqrt(v[1] * v[1] + v[2] * v[2] + v[3] * v[3])
    if l <= 0 then return {0, 0, 0} end
    return {v[1] * 4096 / l, v[2] * 4096 / l, v[3] * 4096 / l}
  end
  local x, y, z = s16(v[1]), s16(v[2]), s16(v[3])
  local q = x * x + y * y + z * z
  if q <= 0 then return {0, 0, 0} end
  local bl = 0
  while 2 ^ bl <= q do bl = bl + 1 end
  local lz = 32 - bl
  lz = lz - lz % 2
  local sh = floor((31 - lz) / 2)
  local i = lz >= 24 and q * 2 ^ (lz - 24) or floor(q / 2 ^ (24 - lz))
  local f = M.TAB[i - 0x40]
  local d = 2 ^ sh
  return {s16(floor(f * x / d)), s16(floor(f * y / d)), s16(floor(f * z / d))}
end

-- MatrixNormal (0x800302D0): keep row 1; r2 = r0 x r1, r0 = r1 x r2; each row to length 4096.
function M.normal(m, exact)
  local r0, r1 = {m[1], m[2], m[3]}, {m[4], m[5], m[6]}
  local r2 = cross(r0, r1, exact)
  r0 = cross(r1, r2, exact)
  local a, b, c = M.vnorm(r0, exact), M.vnorm(r1, exact), M.vnorm(r2, exact)
  return {a[1], a[2], a[3], b[1], b[2], b[3], c[1], c[2], c[3]}
end

local function addCol0(m, s, exact)
  local r = {}
  for i = 1, 9 do r[i] = m[i] end
  for i = 0, 2 do
    local v = r[3 * i + 1] + s[i + 1]
    r[3 * i + 1] = exact and s16(v) or v
  end
  return r
end

M.REST_BAG = {m = {-4096, 0, 0, 0, -4096, 0, 0, 0, 4096}, t = M.BAG}   -- RotMatrix(0, 0, 0x800) is exact
M.TIP_FRAME = {m = {4096, 0, 0, 0, 4096, 0, 0, 0, 4096}, t = M.TIP}

-- The bag (M2) and tip (M3) world frames from the hand frame and the sway s (nil = no sway: the rest pose).
function M.frames(hand, s, exact)
  local M2 = M.comp(hand, M.REST_BAG, exact)
  if s then M2 = {m = M.normal(addCol0(M2.m, s, exact), exact), t = M2.t} end
  local M3 = M.comp(M2, M.TIP_FRAME, exact)
  if s then
    local h = exact and {floor(s[1] / 2), floor(s[2] / 2), floor(s[3] / 2)} or {s[1] / 2, s[2] / 2, s[3] / 2}
    M3 = {m = M.normal(addCol0(M3.m, h, exact), exact), t = M3.t}
  end
  return M2, M3
end

-- One vanilla draw: s from the state's prev and the hand, prev = P. Returns s, M2, M3.
function M.draw(st, hand, exact)
  local P = M.point(hand, exact)
  local s = M.sway(st.prev, P)
  st.prev = P
  local M2, M3 = M.frames(hand, s, exact)
  return s, M2, M3
end

-- ------------------------------------------------------------------------------------------------ port: per tick
-- The GMod client draws at the monitor's rate; vanilla runs the draw once per 30 Hz tick. st = {} per player:
--   M.tick(st, k, hand) at every drawn frame with the 30 Hz counter k = floor(time * 30) and the hand frame:
--   the first frame of a new tick runs the vanilla step (s from the previous tick's P). M.seenHolding(st, k) every
--   frame the player is drawn holding another gadget: switching back to the net then keeps prev stale, as vanilla
--   (the equip jerk). Not drawn at all for more than GAP_TICKS: start over. Returns s0, s1: the previous and the
--   current tick's s.
-- CHOICE (port only): a frame rate under 30 skips ticks; the step then spans n ticks and is divided by n (n <= GAP).
function M.tick(st, k, hand)
  if st.k == k then return st.s0, st.s1 end
  local P = M.point(hand, false)
  local gap = st.k and (k - st.k) or nil
  local switched = st.seen ~= nil and k - st.seen <= M.GAP_TICKS and st.seen > (st.k or -math.huge)
  if not gap or gap <= 0 or (gap > M.GAP_TICKS and not switched) then
    st.prev, st.s1 = nil, nil                        -- start over (out of view, first time): no jerk
  end
  local s
  if st.prev and gap > 1 and gap <= M.GAP_TICKS then  -- frame rate under 30: one step over n ticks
    local k64 = 2 ^ M.SHIFT / gap
    s = {clamp((st.prev[1] - P[1]) * k64), clamp((st.prev[2] - P[2]) * k64 + M.BIAS_Y), clamp((st.prev[3] - P[3]) * k64)}
  else
    s = M.sway(st.prev, P)                           -- vanilla step (after a switch: the stale prev's jerk)
  end
  st.s0 = st.s1 or s
  st.s1 = s
  st.prev = P
  st.k = k
  st.seen = k
  return st.s0, st.s1
end

-- The player was drawn this frame holding another gadget: a switch to the net keeps the stale prev (vanilla jerk).
function M.seenHolding(st, k) st.seen = k end

-- Drawn s between ticks: s0 -> s1 by the fraction of the tick (CHOICE: a blend for the frames between ticks; the
-- tick values themselves are vanilla). smooth = false: s1 as is (steps at 30 fps).
function M.blend(s0, s1, frac, smooth)
  if not s0 or smooth == false then return s1 end
  if frac < 0 then frac = 0 elseif frac > 1 then frac = 1 end
  return {s0[1] + (s1[1] - s0[1]) * frac, s0[2] + (s1[2] - s0[2]) * frac, s0[3] + (s1[3] - s0[3]) * frac}
end

-- ------------------------------------------------------------------------------------------------ GMod frames
-- Model / hand frame of the gadget in GMod = C . (PSX hand frame) x 0.25, C = (x, y, z) -> (x, z, -y)
-- (builder/apeexport.py C). The PSX world used here is C^T . GMod world x 4, the same axes the levels are built with
-- (builder/levels: GMod = C . PSX x 0.25). The axes matter: MatrixNormal rebuilds row 2 from rows 0 and 1, so the
-- z part of s (PSX world z = GMod y) never changes the net (MEASURED: all 1199 traced draws come out the same with
-- s.z = 0). In vanilla the net swings for hand motion along world x and y (vertical) only; so does the port.
M.SCALE = 4                  -- PSX units per GMod unit (the export's 0.25)
-- GMod hand frame (pos, forward, left, up as {x, y, z}) -> PSX hand matrix (floats).
function M.fromGmod(pos, F, L, U)
  local c0 = {F[1], -F[3], F[2]}          -- C^T F       (PSX local x = model x)
  local c1 = {-U[1], U[3], -U[2]}         -- C^T (-U)    (PSX local y = model -z)
  local c2 = {L[1], -L[3], L[2]}          -- C^T L       (PSX local z = model y)
  local m = {}
  for i = 1, 3 do m[3 * i - 2], m[3 * i - 1], m[3 * i] = c0[i] * 4096, c1[i] * 4096, c2[i] * 4096 end
  local k = M.SCALE
  return {m = m, t = {pos[1] * k, -pos[3] * k, pos[2] * k}}
end

-- PSX frame -> GMod bone frame: rows of the 3x4 world matrix {{xx, yx, zx, px}, ...} of the bone whose local axes are
-- the SMD axes (C . PSX local). R_g = C R C^T / 4096, p = C t / 4.
function M.toGmod(F)
  local m, t = F.m, F.t
  local function R(i, j) return m[3 * (i - 1) + j] / 4096 end
  -- C = rows (1,0,0) / (0,0,1) / (0,-1,0); R_g[a][b] = sum C[a][i] R[i][j] C[b][j]
  local Cm = {{1, 0, 0}, {0, 0, 1}, {0, -1, 0}}
  local out = {}
  for a = 1, 3 do
    local row = {}
    for b = 1, 3 do
      local v = 0
      for i = 1, 3 do
        for j = 1, 3 do
          local c = Cm[a][i] * Cm[b][j]
          if c ~= 0 then v = v + c * R(i, j) end
        end
      end
      row[b] = v
    end
    local p = 0
    for i = 1, 3 do p = p + Cm[a][i] * t[i] end
    row[4] = p / M.SCALE
    out[a] = row
  end
  return out
end

-- The three bone frames (GMod world, rows as toGmod) of the held net: handle = the hand, bag, tip; s = drawn sway
-- (nil = rest pose).
function M.bones(pos, F, L, U, s)
  local hand = M.fromGmod(pos, F, L, U)
  local M2, M3 = M.frames(hand, s, false)
  return M.toGmod(hand), M.toGmod(M2), M.toGmod(M3)
end

return M
