-- [helper/spawnfx] Client drawers for the vanilla effect systems of core/catch_fx.lua (moved here from
-- effects/spikegmod_catch.lua so the capture and the level-entry warp share them; research/NOTES.md "Capture effect",
-- "Level-entry warp"). DrawSnap(centre, snapshot): spheres, rings, sprites, streaks, bolts, in that order, additive,
-- unlit (meshes: no shadow). Call it from the translucent pass (GadgetDraw.Later).
local F = SpikeGmod and SpikeGmod.CatchFx
local M = {}
local U = 0.25                      -- PSX -> GMod units (exporter scale)

local mats = {}
local function mat(name)
  local m = mats[name]
  if m == nil then
    m = Material("spikegmod/fx/catch_" .. name)
    if not m or m:IsError() then m = Material("sprites/light_glow02_add") end   -- a build without the textures
    mats[name] = m
  end
  return m
end

local function col(rgb, k)          -- PSX colour (128 = texel as is) -> vertex colour
  k = (k or 1) * 2
  return math.Clamp(rgb[1] * k, 0, 255), math.Clamp(rgb[2] * k, 0, 255), math.Clamp(rgb[3] * k, 0, 255)
end
-- PSX offset from the centre -> world.
local function W(centre, p)
  local x, y, z = F.toGmod(p)
  return centre + Vector(x, y, z)
end

-- p1 p2 / p3 p4 = PSX vertex order 0 1 / 2 3 (triangles 0-1-2, 1-3-2); uv = {u0, v0, u1, v1, u2, v2, u3, v3}.
local function quad(p1, p2, p3, p4, uv, r, g, b)
  mesh.Position(p1); mesh.TexCoord(0, uv[1], uv[2]); mesh.Color(r, g, b, 255); mesh.AdvanceVertex()
  mesh.Position(p2); mesh.TexCoord(0, uv[3], uv[4]); mesh.Color(r, g, b, 255); mesh.AdvanceVertex()
  mesh.Position(p3); mesh.TexCoord(0, uv[5], uv[6]); mesh.Color(r, g, b, 255); mesh.AdvanceVertex()
  mesh.Position(p2); mesh.TexCoord(0, uv[3], uv[4]); mesh.Color(r, g, b, 255); mesh.AdvanceVertex()
  mesh.Position(p4); mesh.TexCoord(0, uv[7], uv[8]); mesh.Color(r, g, b, 255); mesh.AdvanceVertex()
  mesh.Position(p3); mesh.TexCoord(0, uv[5], uv[6]); mesh.Color(r, g, b, 255); mesh.AdvanceVertex()
end

-- Rings (EXE 0x8006FA10): per segment inner k, inner k+1, outer k, outer k+1; u around, v inner -> outer.
local function drawRing(centre, r)
  local cr, cg, cb = col(r.rgb)
  if cr + cg + cb <= 0 then return end
  local pts, t = F.ringPoints(r)
  local side = F.RING_TEX_SIZE[t.tex] or 64
  local v1 = t.dv / side
  render.SetMaterial(mat(t.tex))
  mesh.Begin(MATERIAL_TRIANGLES, 2 * (#pts - 1))
  for k = 1, #pts - 1 do
    local a, b = pts[k], pts[k + 1]
    quad(W(centre, a.inner), W(centre, b.inner), W(centre, a.outer), W(centre, b.outer),
         {a.u / side, 0, b.u / side, 0, a.u / side, v1, b.u / side, v1}, cr, cg, cb)
  end
  mesh.End()
end

-- Sprites (EXE 0x80069920): screen-facing, centred, 4 w PSX (w GMod units) wide, 1.0675 x that tall per h; the
-- right-top corner takes (u, v + dv).
-- [helper/victorysparkle] blend "quarter" (op 0x2D, tpage 0x7C = B + F/4): the same additive draw at a quarter.
local function drawSprite(centre, s, right, up)
  local cr, cg, cb = col(s.rgb, s.blend == "quarter" and 0.25 or 1)
  if cr + cg + cb <= 0 then return end
  local tx = F.TEX[s.tex]
  local c = W(centre, s.pos)
  local hw, hh = right * (F.sizeUnits(s.w) / 2), up * (F.sizeUnits(s.h) / 2)   -- 4 PSX a size unit (EXE SZ >> 2)
  local du, dv = tx.du / tx.size, tx.dv / tx.size
  render.SetMaterial(mat(s.tex))
  mesh.Begin(MATERIAL_TRIANGLES, 2)
  quad(c - hw + hh, c + hw + hh, c - hw - hh, c + hw - hh, {0, 0, 0, dv, du, 0, du, dv}, cr, cg, cb)
  mesh.End()
end

-- Streaks (EXE 0x8006F3D0): a ribbon pos -> pos + 3 vel, 4 w PSX wide, raw texels at B + F/4 (= colour 32 / 128).
local function drawStreak(centre, s, eye)
  local a, b = W(centre, s.from), W(centre, s.to)
  local dir = b - a
  if dir:LengthSqr() < 1e-6 then return end
  local side = dir:Cross(a - eye)
  if side:LengthSqr() < 1e-9 then return end
  side:Normalize()
  side = side * (F.sizeUnits(s.w) / 2)
  local name = s.tex or "streak"   -- [helper/victorysparkle] entry 4 = the gold spark (kind 0x26)
  local tx = F.TEX[name] or F.TEX.streak
  local du, dv = tx.du / tx.size, tx.dv / tx.size
  render.SetMaterial(mat(name))
  mesh.Begin(MATERIAL_TRIANGLES, 2)
  quad(a + side, b + side, a - side, b - side, {0, 0, du, 0, 0, dv, du, dv}, 64, 64, 64)
  mesh.End()
end

-- Sphere (EXE 0x8006E5B4, type 1): 12 x 12 lat / long grid (lat -90..90 deg in 11 steps, long 11 steps), radius r,
-- turning about the vertical (-(counter << 6) per tick), the cloud texture x grey / 128. UV per cell: GUESS (u along
-- the longitude, v along the latitude over the 64 x 64 rect).
local function drawSphere(centre, sp, tick)
  if sp.grey <= 0 or sp.r <= 0 then return end
  local g = math.Clamp(sp.grey * 2, 0, 255)
  local rot = -tick * 64 * 2 * math.pi / 4096
  local P = {}
  for i = 0, 11 do
    P[i] = {}
    local lat = (i * 2048 / 11 - 1024) * 2 * math.pi / 4096
    for j = 0, 11 do
      local lon = j * 4096 / 11 * 2 * math.pi / 4096 + rot
      P[i][j] = W(centre, {math.cos(lat) * math.cos(lon) * sp.r, math.sin(lat) * sp.r,
                           math.cos(lat) * math.sin(lon) * sp.r})
    end
  end
  render.SetMaterial(mat("cloud"))
  mesh.Begin(MATERIAL_TRIANGLES, 2 * 11 * 11)
  local k = 63 / 64 / 11
  for i = 0, 10 do
    for j = 0, 10 do
      quad(P[i][j], P[i][j + 1], P[i + 1][j], P[i + 1][j + 1],
           {j * k, i * k, (j + 1) * k, i * k, j * k, (i + 1) * k, (j + 1) * k, (i + 1) * k}, g, g, g)
    end
  end
  mesh.End()
end

-- [helper/spawnfx] Bolts (EXE 0x8006F3D0 with n points): one ribbon through the points, w wide, segment i takes u from
-- u + i du / (n - 1) to u + (i + 1) du / (n - 1), v 0 .. dv across; raw texels, additive (tpage 0x3C): colour 128.
local function drawBolt(centre, b, eye)
  local pts = b.pts
  if #pts < 2 then return end
  local tx = F.TEX[F.BOLT.tex]
  local n = #pts - 1
  local dv = tx.dv / tx.size
  render.SetMaterial(mat(F.BOLT.tex))
  mesh.Begin(MATERIAL_TRIANGLES, 2 * n)
  for i = 1, n do
    local a, c = W(centre, pts[i]), W(centre, pts[i + 1])
    local side = (c - a):Cross(a - eye)
    if side:LengthSqr() > 1e-9 then side:Normalize() end
    side = side * (F.sizeUnits(b.w) / 2)
    local u0, u1 = (i - 1) * tx.du / n / tx.size, i * tx.du / n / tx.size
    quad(a + side, c + side, a - side, c - side, {u0, 0, u1, 0, u0, dv, u1, dv}, 255, 255, 255)
  end
  mesh.End()
end

function M.DrawSnap(centre, s)
  F = F or (SpikeGmod and SpikeGmod.CatchFx)
  if not F or not s then return end
  local eye = EyePos()
  local ang = EyeAngles()
  local right, up = ang:Right(), ang:Up()
  for _, sp in ipairs(s.spheres) do drawSphere(centre, sp, s.tick) end
  for _, r in ipairs(s.rings) do drawRing(centre, r) end
  for _, sp in ipairs(s.sprites) do drawSprite(centre, sp, right, up) end
  for _, st in ipairs(s.streaks) do drawStreak(centre, st, eye) end
  for _, b in ipairs(s.bolts or {}) do drawBolt(centre, b, eye) end
end

return M
