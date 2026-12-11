-- GUESS visual: small sparks orbiting above the head for about 1 s.
function EFFECT:Init(data)
  self.Pos = data:GetOrigin()
  self.Born = CurTime()
  self.Emitter = ParticleEmitter(self.Pos, false)
end
function EFFECT:Think()
  local t = CurTime() - self.Born
  if t > 1 or not self.Emitter then
    if self.Emitter then self.Emitter:Finish() end
    return false
  end
  for i = 0, 2 do
    local a = t * 8 + i * (math.pi * 2 / 3)
    local p = self.Emitter:Add("sprites/light_glow02_add", self.Pos + Vector(math.cos(a) * 12, math.sin(a) * 12, 0))
    if p then
      p:SetDieTime(0.2)
      p:SetStartAlpha(255)
      p:SetEndAlpha(0)
      p:SetStartSize(4)
      p:SetEndSize(1)
      p:SetColor(255, 255, 80)
    end
  end
  return true
end
function EFFECT:Render() end
