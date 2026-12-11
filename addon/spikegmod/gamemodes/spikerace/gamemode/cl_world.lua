-- Spike Race: the course in the world (client only, docs/RACE.md "Markers"). Gates and rings are not entities: the
-- server sends their positions (SR.CL.course) and this file draws them, so nothing can be moved, broken or left behind.
--   Gates (checkpoints, finish): NOT VANILLA (vanilla's race has no gates on an open map, CHOICE look): a circle on
--     the ground (the gate's radius), a light column and the gate's number ("FINISH" for the last). The next gate is
--     yellow, the ones passed grey, later ones blue, the finish white.
--   The 3D arrow to the next gate (helper/race3d, core/sr_arrow.lua): above Spike's head, pointing at the gate in
--     full 3D (tilts up for a high gate, down for a low one), the next-gate colour, drawn with no depth test.
--   Speed rings: the vanilla ring model when the builder made it (models/spikegmod/race_ring.mdl), else a drawn ring
--     of the same size (spikegmod/gm/boost.lua RING_R).
local R, B, A = SR.Race, SR.Boost, SR.Arrow

local BEAM = Material("sprites/physbeam")
local GLOW = Material("sprites/light_glow02_add")
local COL_NEXT, COL_DONE, COL_LATER, COL_FINISH = Color(255, 220, 60), Color(120, 120, 120, 120),
  Color(80, 160, 255, 160), Color(255, 255, 255)
local RING_COL = Color(255, 140, 40)

surface.CreateFont("SRWorld", {font = "Roboto", size = 96, weight = 900})

local function myCp()
  local lp = LocalPlayer()
  if not IsValid(lp) then return nil end
  local id = SR.PlayerId(lp)
  for _, row in ipairs((SR.Live or {}).o or {}) do if row[1] == id then return row[2], row[4] >= 0 end end
  return nil
end
SR.MyCp = myCp

local function circle(center, normal, radius, col, width, segs)
  segs = segs or 32
  local ang = normal:Angle()
  local right, up = ang:Right(), ang:Up()
  local prev
  for i = 0, segs do
    local a = i / segs * math.pi * 2
    local p = center + right * (math.cos(a) * radius) + up * (math.sin(a) * radius)
    if prev then render.DrawBeam(prev, p, width, 0, 1, col) end
    prev = p
  end
end

-- vanilla ring model (built from the player's disc) or nil
local ringModel
local function ringMdl()
  if ringModel == nil then
    ringModel = false
    local path = B.RING_MODEL
    if path and file.Exists(path, "GAME") then
      ringModel = ClientsideModel(path, RENDERGROUP_OPAQUE)
      if IsValid(ringModel) then ringModel:SetNoDraw(true) else ringModel = false end
    end
  end
  return ringModel
end

local function drawRing(r, now)
  local pos = Vector(r[1], r[2], r[3])
  local dir = Vector(r[4], r[5], 0)
  local m = ringMdl()
  if m then
    local ang = dir:Angle()
    ang:RotateAroundAxis(dir, (now * B.RING_SPIN) % 360)
    m:SetPos(pos)
    m:SetAngles(ang)
    m:SetModelScale(B.MODEL_SCALE or 1, 0)
    m:DrawModel()
    return
  end
  render.SetMaterial(BEAM)
  circle(pos, dir, B.RING_R, RING_COL, 10, 28)
  circle(pos, dir, B.RING_R - 8, Color(255, 230, 120), 4, 28)
end

hook.Add("PostDrawTranslucentRenderables", "spikerace_world", function(depth, sky)
  if depth or sky then return end
  local cl = SR.CL
  local c = cl and cl.course
  if not c or not (cl.s == "countdown" or cl.s == "racing" or cl.s == "results") then return end
  local cp, fin = myCp()
  cp = cp or 0
  local now = CurTime()
  -- gates: c.g[1] = the start, c.g[k + 1] = gate k
  local last = #c.g
  for i = 2, last do
    local k = i - 1
    local g = c.g[i]
    local pos = Vector(g[1], g[2], g[3])
    local col = (k <= cp) and COL_DONE or (k == cp + 1 and not fin) and COL_NEXT or COL_LATER
    if i == last and k > cp then col = (k == cp + 1) and COL_FINISH or Color(255, 255, 255, 140) end
    render.SetMaterial(BEAM)
    circle(pos + Vector(0, 0, 4), Vector(0, 0, 1), SR.GATE_R, col, 12, 40)
    if k > cp then
      local h = (k == cp + 1) and 900 or 400
      render.DrawBeam(pos, pos + Vector(0, 0, h), (k == cp + 1) and 48 or 24, 0, 1, col)
      render.SetMaterial(GLOW)
      render.DrawSprite(pos + Vector(0, 0, SR.GATE_H), 96, 96, col)
    end
  end
  -- start line
  local s = c.g[1]
  render.SetMaterial(BEAM)
  circle(Vector(s[1], s[2], s[3] + 4), Vector(0, 0, 1), 96, Color(255, 255, 255, 90), 6, 24)
  -- rings
  for _, r in ipairs(c.r or {}) do drawRing(r, now) end
end)

-- The 3D arrow (core/sr_arrow.lua). SR.Arrow3D = what it shows now (the bridge's testplan reads it):
-- {on, yaw, pitch (smoothed), want = {yaw, pitch}, dz, hint, finish}. Pitch = elevation, up = positive.
SR.Arrow3D = {on = false}
local arrowCur

local function myRow()
  local lp = LocalPlayer()
  if not IsValid(lp) then return nil end
  local id = SR.PlayerId(lp)
  for _, row in ipairs((SR.Live or {}).o or {}) do if row[1] == id then return row end end
  return nil
end

local function arrowUpdate()
  local st = SR.Arrow3D
  local lp = LocalPlayer()
  local g, finish
  if IsValid(lp) and lp:Alive() and lp:GetObserverMode() == OBS_MODE_NONE then g, finish = A.target(SR.CL, myRow()) end
  if not g then st.on = false; st.hint = nil; arrowCur = nil; return st end
  local feet = lp:GetPos()
  -- aim from the feet to the gate's ground centre: the arrow floats as far above Spike as the aim point above the
  -- gate, so a gate on Spike's level reads level
  local yaw, pitch = A.aim({feet.x, feet.y, feet.z}, g)
  arrowCur = A.smooth(arrowCur, {yaw, pitch}, RealFrameTime())
  st.on, st.finish = true, finish
  st.want = {yaw, pitch}
  st.yaw, st.pitch = arrowCur[1], arrowCur[2]
  st.dz = g[3] - feet.z
  st.hint = A.hint(st.dz)
  return st
end
SR.ArrowUpdate = arrowUpdate

hook.Add("PostDrawTranslucentRenderables", "spikerace_arrow", function(depth, sky)
  if depth or sky then return end
  local st = arrowUpdate()
  if not st.on then return end
  local lp = LocalPlayer()
  local CV = SpikeGmod and SpikeGmod.CameraView
  local spikeCam = CV ~= nil and CV.Active(lp) and not (CV.S and CV.S.look)   -- look mode is a first-person view
  local feet, eye, fwd = lp:GetPos(), EyePos(), EyeAngles():Forward()
  local at = A.anchor(spikeCam, {feet.x, feet.y, feet.z}, lp:OBBMaxs().z, {eye.x, eye.y, eye.z}, {fwd.x, fwd.y, fwd.z})
  at[3] = at[3] + A.bob(CurTime())
  local tris = A.mesh(at, st.yaw, st.pitch, {eye.x, eye.y, eye.z})
  local col = st.finish and COL_FINISH or COL_NEXT
  render.SetColorMaterial()
  cam.IgnoreZ(true)   -- CHOICE: walls never hide it
  mesh.Begin(MATERIAL_TRIANGLES, #tris * 2)
  for _, t in ipairs(tris) do
    local r, gg, b = math.floor(col.r * t[4]), math.floor(col.g * t[4]), math.floor(col.b * t[4])
    for _, v in ipairs({t[1], t[2], t[3], t[1], t[3], t[2]}) do   -- both windings: one is culled
      mesh.Position(Vector(v[1], v[2], v[3]))
      mesh.Color(r, gg, b, 235)
      mesh.AdvanceVertex()
    end
  end
  mesh.End()
  cam.IgnoreZ(false)
end)

-- Gate numbers, facing the viewer.
hook.Add("PostDrawTranslucentRenderables", "spikerace_world_text", function(depth, sky)
  if depth or sky then return end
  local cl = SR.CL
  local c = cl and cl.course
  if not c or not (cl.s == "countdown" or cl.s == "racing") then return end
  local cp = myCp() or 0
  local eye = EyePos()
  for i = 2, #c.g do
    local k = i - 1
    if k > cp then
      local g = c.g[i]
      local pos = Vector(g[1], g[2], g[3] + SR.GATE_H + 60)
      local ang = (eye - pos):Angle()
      ang = Angle(0, ang.y - 90, 90)
      cam.Start3D2D(pos, ang, 1)
        draw.SimpleTextOutlined(i == #c.g and "FINISH" or tostring(k), "SRWorld", 0, 0,
          (k == cp + 1) and COL_NEXT or Color(200, 220, 255), TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER, 3, Color(0, 0, 0))
      cam.End3D2D()
    end
  end
end)

-- The boost: the vanilla ring sound (spikegmod/gm/boost.lua SOUND, through the addon's sound backend); the HUD draws
-- speed streaks while it lasts (cl_hud.lua, CHOICE: the camera belongs to the addon's camera code).
function SR.OnBoost(i)
  local SE = SpikeGmod and SpikeGmod.SoundEvents
  if B.SOUND and SE and SE.Play then SE.Play(B.SOUND, {self2d = true}) end
end
