-- [helper/stadium-fireballs] Spike's burn after a fireball hit (docs/stadium.md "Lava fireballs"). Vanilla EXE
-- 0x8006C2E8(2) (damage word high byte 0x200, contact handler 0x80067494) starts effect type 2 for 50 ticks
-- (0x800BAD78 +2 / +6; MEASURED: the timer reads 0x32 at the hit and counts down); each tick 0x8006C474 spawns particle
-- kind 2 (table 0x800B175C) at Spike + (-32..31, -(32..95), -32..31) PSX and kind 0x1C / 7 on odd / even timer ticks,
-- and every 4th tick 0x8006D588. The particle scripts were not decoded: APPROXIMATED as grey smoke + small flames
-- rising from Spike's body for 50 ticks (look GUESS). Started by util.Effect("spikegmod_burn") with the entity = Spike.
local TICKS = 50
function EFFECT:Init(data)
  self.ent = data:GetEntity()
  self.t0 = CurTime()
  self.last = -1
  self:SetRenderBounds(Vector(-64, -64, -16), Vector(64, 64, 96))
  if IsValid(self.ent) then self:SetPos(self.ent:GetPos()) end
end
function EFFECT:Think()
  local ent = self.ent
  if not IsValid(ent) or (ent.Alive and not ent:Alive()) then return false end
  local t = math.floor((CurTime() - self.t0) * 30)
  if t >= TICKS then return false end
  if t == self.last then return true end
  self.last = t
  local base = ent:GetPos()
  self:SetPos(base)
  local em = ParticleEmitter(base, false)
  if not em then return true end
  -- kind 2 at Spike + (+-8, 8..24 up, +-8) u (EXE offsets / 4)
  local at = base + Vector(math.Rand(-8, 8), math.Rand(-8, 8), math.Rand(8, 24))
  local p = em:Add("particle/particle_smokegrenade", at)
  if p then
    p:SetVelocity(Vector(math.Rand(-6, 6), math.Rand(-6, 6), math.Rand(20, 35)))
    p:SetDieTime(math.Rand(0.5, 0.8)); p:SetStartAlpha(150); p:SetEndAlpha(0)
    p:SetStartSize(4); p:SetEndSize(12); p:SetRoll(math.Rand(0, 360)); p:SetColor(60, 55, 50)
  end
  local f = em:Add("effects/fire_cloud1", at)                     -- kind 0x1C / 7 alternating: a small flame (GUESS)
  if f then
    f:SetVelocity(Vector(0, 0, math.Rand(25, 40)))
    f:SetDieTime(math.Rand(0.2, 0.35)); f:SetStartAlpha(220); f:SetEndAlpha(0)
    f:SetStartSize(t % 2 == 0 and 6 or 4); f:SetEndSize(1); f:SetColor(255, 170, 90)
  end
  em:Finish()
  return true
end
function EFFECT:Render() end
