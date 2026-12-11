-- Spike Race: the 3D arrow to the next gate (helper/race3d, docs/RACE.md "HUD"). Pure maths, no GMod calls, so it is
-- tested on stubs (tests/lua/test_spikerace_arrow.lua); cl_world.lua draws it, cl_hud.lua prints the height hint.
-- NOT VANILLA: vanilla's races (Stadium / Gladiator Attack) run a fixed track and have no arrow (docs/RACE.md "Vanilla").
--   Placement (CHOICE): above Spike's head while the Spike camera (spikegmod/camera.lua, always third person) has the
--     view, so it never covers Spike; else (noclip, plain GMod view) 60 u ahead of the eye at chest height.
--   Direction: straight at the next gate's centre in full 3D. Pitch here is ELEVATION in degrees, up = positive, so a
--     gate below gives pitch < 0 (GMod's Angle pitch is the other way round: Angle(-pitch, yaw, 0)).
--   Shape (CHOICE): a square shaft and a four-sided head, built per frame from triangles (no model, no disc data),
--     shaded by a fixed light, sorted back to front so it reads right with no depth test (walls never hide it).
local M = {}

M.LENGTH = 40            -- u, tail to tip (CHOICE)
M.HEAD_UP = 30           -- u above the top of Spike's hull (CHOICE)
M.AHEAD = 60             -- u ahead of the eye when the Spike camera is off (spec)
M.CHEST = 20             -- u below the eye there (CHEST height, CHOICE)
M.HINT_MIN = 64          -- u: |dz| above this prints the height hint (spec)
M.RATE = 10              -- 1/s: smooth turn, exponential approach (CHOICE: ~0.1 s to 63 %)
M.BOB_AMP, M.BOB_HZ = 3, 0.8   -- u, Hz (CHOICE)

-- the next gate for my live row {id, cp, dist, fin, out}, or nil when the arrow is hidden:
-- not racing, no row (spectating), finished, out, or no such gate. Returns {x, y, z}, is the finish.
function M.target(cl, row)
  if type(cl) ~= "table" or cl.s ~= "racing" then return nil end
  if type(row) ~= "table" or (row[4] or -1) >= 0 or row[5] == 1 then return nil end
  local c = cl.course
  local k = (row[2] or 0) + 1
  local g = c and c.g and c.g[k + 1]       -- c.g[1] = the start, c.g[k + 1] = gate k
  if not g then return nil end
  return g, k == (cl.ncp or #c.g - 1)
end

-- yaw (deg, GMod convention: atan2(dy, dx)) and elevation pitch (deg, up = positive) from p to q
function M.aim(p, q)
  local dx, dy, dz = q[1] - p[1], q[2] - p[2], q[3] - p[3]
  local flat = math.sqrt(dx * dx + dy * dy)
  if flat < 1e-6 and math.abs(dz) < 1e-6 then return 0, 0 end
  return math.deg(math.atan2(dy, dx)), math.deg(math.atan2(dz, flat))
end

-- "↑ 120 u" / "↓ 120 u" when the gate is more than HINT_MIN above / below, else nil
function M.hint(dz)
  if math.abs(dz) <= M.HINT_MIN then return nil end
  return string.format("%s %d u", dz > 0 and "\226\134\145" or "\226\134\147", math.floor(math.abs(dz) + 0.5))
end

local function wrap(a) a = (a + 180) % 360 - 180 return a end
M.wrap = wrap

-- one smoothing step: cur, want = {yaw, pitch}; dt in s. Yaw takes the short way round. nil cur snaps.
function M.smooth(cur, want, dt)
  if not cur then return {want[1], want[2]} end
  local f = 1 - math.exp(-M.RATE * math.max(0, dt))
  return {wrap(cur[1] + wrap(want[1] - cur[1]) * f), cur[2] + (want[2] - cur[2]) * f}
end

function M.bob(t) return M.BOB_AMP * math.sin(t * M.BOB_HZ * 2 * math.pi) end

-- where the arrow floats: above the head (Spike camera on: pos = feet, top = hull height) or ahead of the eye
-- (eye, forward unit vector as {x, y, z})
function M.anchor(spikeCam, feet, top, eye, fwd)
  if spikeCam then return {feet[1], feet[2], feet[3] + top + M.HEAD_UP} end
  return {eye[1] + fwd[1] * M.AHEAD, eye[2] + fwd[2] * M.AHEAD, eye[3] + fwd[3] * M.AHEAD - M.CHEST}
end

-- the arrow's basis for yaw / elevation pitch: forward, left, up (right-handed: forward x left = up)
function M.basis(yaw, pitch)
  local y, p = math.rad(yaw), math.rad(pitch)
  local cy, sy, cp, sp = math.cos(y), math.sin(y), math.cos(p), math.sin(p)
  return {cp * cy, cp * sy, sp}, {-sy, cy, 0}, {-sp * cy, -sp * sy, cp}
end

-- local shape, x along the arrow (centre at 0): {a, b, c} triangles in (x, left, up), outward (counter-clockwise)
local function shape(L)
  local t, s0, s1, w = -L / 2, L * 0.05, L / 2, L * 0.11
  local h = L * 0.28
  local tris = {}
  local function quad(a, b, c, d) tris[#tris + 1] = {a, b, c}; tris[#tris + 1] = {a, c, d} end
  -- shaft box
  local B = {{t, -w, -w}, {t, w, -w}, {t, w, w}, {t, -w, w}}
  local F = {{s0, -w, -w}, {s0, w, -w}, {s0, w, w}, {s0, -w, w}}
  quad(B[1], B[4], B[3], B[2])
  for i = 1, 4 do local j = i % 4 + 1 quad(B[i], B[j], F[j], F[i]) end
  -- head: square base, four sides to the tip
  local H = {{s0, -h, -h}, {s0, h, -h}, {s0, h, h}, {s0, -h, h}}
  local tip = {s1, 0, 0}
  quad(H[1], H[4], H[3], H[2])
  for i = 1, 4 do local j = i % 4 + 1 tris[#tris + 1] = {H[i], H[j], tip} end
  return tris
end
M.TIP = {0.5, 0, 0}       -- the tip, as a fraction of LENGTH along x

local LIGHT = {0.3, 0.2, 0.93}

local function sub(a, b) return {a[1] - b[1], a[2] - b[2], a[3] - b[3]} end
local function cross(a, b) return {a[2] * b[3] - a[3] * b[2], a[3] * b[1] - a[1] * b[3], a[1] * b[2] - a[2] * b[1]} end
local function dot(a, b) return a[1] * b[1] + a[2] * b[2] + a[3] * b[3] end

-- world point of local (x, left, up)
function M.place(pos, yaw, pitch, v)
  local f, r, u = M.basis(yaw, pitch)
  return {pos[1] + f[1] * v[1] + r[1] * v[2] + u[1] * v[3], pos[2] + f[2] * v[1] + r[2] * v[2] + u[2] * v[3],
          pos[3] + f[3] * v[1] + r[3] * v[2] + u[3] * v[3]}
end

-- the arrow as world triangles {a, b, c, shade, n = outward normal}, back to front from eye. cl_world.lua sends each
-- triangle in both windings (one is culled), so the draw does not depend on the engine's cull order.
function M.mesh(pos, yaw, pitch, eye, L)
  L = L or M.LENGTH
  local out = {}
  for _, tri in ipairs(shape(L)) do
    local a, b, c = M.place(pos, yaw, pitch, tri[1]), M.place(pos, yaw, pitch, tri[2]), M.place(pos, yaw, pitch, tri[3])
    local n = cross(sub(b, a), sub(c, a))
    local len = math.sqrt(dot(n, n))
    local d = len > 0 and dot(n, LIGHT) / len or 0
    local mid = {(a[1] + b[1] + c[1]) / 3, (a[2] + b[2] + c[2]) / 3, (a[3] + b[3] + c[3]) / 3}
    local e = sub(mid, eye)
    out[#out + 1] = {a, b, c, 0.55 + 0.45 * math.max(0, d), dist = dot(e, e), n = n}
  end
  table.sort(out, function(x, y) return x.dist > y.dist end)
  return out
end

return M
