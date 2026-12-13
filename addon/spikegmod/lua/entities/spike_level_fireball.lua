-- Stadium Attack's lava fireball (docs/stadium.md "Lava fireballs"): the red rock the builder compiles from the
-- player's disc (builder/levels/actors.py export_fireballs), one per .ZED record, placed by autorun/spikegmod_levels.lua
-- at the record (the centre of its launch circle). The flight is NOT networked per tick: every client runs the same
-- pure simulation (levels/fireballs.lua) from the shared clock GetGlobal2Float("SpikeFireballT0") and seed
-- GetGlobal2Int("SpikeFireballSeed"), as the server does for the hits, so 3+ players see the same balls where they hurt.
-- Not solid (vanilla: an attack sphere only).
-- Effects (client, APPROXIMATED: the particle scripts 0xC8 / 0xC9 / 0xCA of overlay table 0x8013DF28 were not
-- decoded; look from research-copy shots, wt/stadium-fireballs-scratch/seq_*.png): a white-yellow -> orange flame
-- trail left at the ball every tick (vanilla: 2 x 0xC8 per tick + 0xC9 one tick in 8), and at a relaunch a splash of
-- 16 lava drops (vanilla: 16 x 0xCA + 2 x 0x80070284) at the launch point.
AddCSLuaFile()
ENT.Type = "anim"
ENT.Base = "base_anim"
ENT.PrintName = "Lava fireball (Stadium Attack)"
ENT.Spawnable = false
ENT.AutomaticFrameAdvance = false
ENT.RenderGroup = RENDERGROUP_OPAQUE

function ENT:SetupDataTables()
  self:NetworkVar("Int", 0, "FireIndex")     -- index in the level data's fireballs list
end

function ENT:Initialize()
  if SERVER then
    self:SetSolid(SOLID_NONE)
    self:SetMoveType(MOVETYPE_NONE)
  else
    -- the flight goes up to ~790 u over the record and 75 u round it (r 300 PSX, vy -159: GAME DATA / EXE)
    self:SetRenderBounds(Vector(-110, -110, -60), Vector(110, 110, 860))
  end
  self:DrawShadow(false)
end

function ENT:UpdateTransmitState() return TRANSMIT_ALWAYS end   -- seen from far across the lava

-- the shared simulation (one per client, rebuilt when the seed or clock changes); nil without level data
local function sim()
  local F, data = SpikeGmod and SpikeGmod.Fireballs, SpikeGmod and SpikeGmod.LevelData
  if not (F and data and data.fireballs) then return nil end
  local seed, t0 = GetGlobal2Int("SpikeFireballSeed", 0), GetGlobal2Float("SpikeFireballT0", 0)
  local s = SpikeGmod.FireballSimCL
  if not s or s.seedKey ~= seed or s.t0 ~= t0 then
    s = F.newSim(data.fireballs, seed); s.seedKey, s.t0 = seed, t0
    SpikeGmod.FireballSimCL = s
  end
  return s, F
end

if CLIENT then
  local TRAIL = "effects/fire_cloud1"          -- HL2 material (CHOICE look)
  local GLOW = "sprites/light_glow02_add"
  local GLOW_MAT = Material(GLOW)

  function ENT:Draw()
    local s, F = sim()
    if not s then return end
    local tt = (CurTime() - s.t0) * 30
    local p = F.drawPos(s, self:GetFireIndex(), tt)
    if not p then return end
    self:SetRenderOrigin(Vector(p.x, p.y, p.z))
    self:SetupBones()
    self:DrawModel()
    self:SetRenderOrigin(nil)
    render.SetMaterial(GLOW_MAT)
    render.DrawSprite(Vector(p.x, p.y, p.z), 40, 40, Color(255, 200, 120, 200))   -- the glow round the rock (CHOICE)
  end

  -- one emission per 30 Hz tick; splash on a relaunch tick
  function ENT:Think()
    local s, F = sim()
    if not s then return end
    local i = self:GetFireIndex()
    local t = math.floor((CurTime() - s.t0) * 30 + 1e-6)
    local last = self.lastTick
    self.lastTick = t
    if last == nil or t <= last then return end
    if t - last > 3 then last = t - 1 end                          -- after a pause: do not replay old ticks
    local p = F.pos(s, i, t)
    local pos = Vector(p.x, p.y, p.z)
    local em = ParticleEmitter(pos, false)
    if not em then return end
    for _ = 1, (math.random(8) == 1) and 3 or 2 do                 -- 2 x 0xC8 (+ 0xC9 one tick in 8), approximated
      local q = em:Add(TRAIL, pos + VectorRand() * 3)
      if q then
        q:SetVelocity(VectorRand() * 6 + Vector(0, 0, 10))
        q:SetDieTime(math.Rand(0.3, 0.5))                          -- GUESS
        q:SetStartAlpha(230); q:SetEndAlpha(0)
        q:SetStartSize(math.Rand(9, 13)); q:SetEndSize(math.Rand(3, 6))
        q:SetRoll(math.Rand(0, 360)); q:SetRollDelta(math.Rand(-2, 2))
        q:SetColor(255, math.random(170, 230), math.random(90, 150))
      end
    end
    for _, r in ipairs(F.relaunches(s, i, last, t)) do             -- the splash at the launch point (approximated)
      local at = Vector(r.pos.x, r.pos.y, r.pos.z + 8)             -- the lava top is 32 PSX (8 u) over the record
      for _ = 1, 16 do
        local q = em:Add(GLOW, at)
        if q then
          q:SetVelocity(Vector(math.Rand(-40, 40), math.Rand(-40, 40), math.Rand(60, 140)))
          q:SetGravity(Vector(0, 0, -400))
          q:SetDieTime(math.Rand(0.5, 0.8))
          q:SetStartAlpha(255); q:SetEndAlpha(0)
          q:SetStartSize(math.Rand(5, 8)); q:SetEndSize(2)
          q:SetColor(255, math.random(110, 160), 40)
          q:SetCollide(false)
        end
      end
    end
    em:Finish()
    self:SetNextClientThink(CurTime())
    return true
  end
end
